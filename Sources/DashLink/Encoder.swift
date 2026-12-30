import CoreMedia
import CoreVideo
import DashCore
import Foundation
import VideoToolbox

/// Encodes pictures the way the dash's decoder expects: H.264 Baseline 4.1, a key frame every second.
public final class Encoder {
    private var session: VTCompressionSession?
    private var count = 0
    public private(set) var pool: CVPixelBufferPool?

    public init?(bitrate: Int = 400_000) {
        let hardware = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: false] as CFDictionary
        let shape = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: Picture.width,
                     kCVPixelBufferHeightKey: Picture.height, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(Picture.width), height: Int32(Picture.height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: hardware, imageBufferAttributes: shape, compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
            compressionSessionOut: &session) == noErr, let s = session else { return nil }
        let want: [(CFString, Any)] = [
            (kVTCompressionPropertyKey_RealTime, true), (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Baseline_4_1),
            (kVTCompressionPropertyKey_AllowFrameReordering, false), (kVTCompressionPropertyKey_ExpectedFrameRate, Picture.fps),
            (kVTCompressionPropertyKey_MaxKeyFrameInterval, Picture.fps), (kVTCompressionPropertyKey_AverageBitRate, bitrate),
            (kVTCompressionPropertyKey_DataRateLimits, [bitrate / 8 * 2, 1]),
        ]
        for (k, v) in want { VTSessionSetProperty(s, key: k, value: v as CFTypeRef) }
        VTCompressionSessionPrepareToEncodeFrames(s)
        pool = VTCompressionSessionGetPixelBufferPool(s)
    }

    deinit { if let s = session { VTCompressionSessionInvalidate(s) } }

    /// Encodes one picture and hands back its units (no start codes). `done` runs on another thread.
    public func encode(_ image: CVPixelBuffer, done: @escaping ([Bytes]) -> Void) {
        guard let s = session else { return done([]) }
        let time = CMTime(value: CMTimeValue(count), timescale: CMTimeScale(Picture.fps))
        let options = count % Picture.fps == 0 ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        count += 1
        let r = VTCompressionSessionEncodeFrame(s, imageBuffer: image, presentationTimeStamp: time, duration: .invalid, frameProperties: options, infoFlagsOut: nil) { status, _, sample in
            done(status == noErr ? sample.map(Self.units) ?? [] : [])
        }
        if r != noErr { done([]) }
    }

    public func finish() { if let s = session { VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid) } }

    static func units(_ sample: CMSampleBuffer) -> [Bytes] {
        var out: [Bytes] = []
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return out }
        let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
        if info?[kCMSampleAttachmentKey_NotSync] as? Bool != true, let f = CMSampleBufferGetFormatDescription(sample) {
            for i in 0..<2 {
                var p: UnsafePointer<UInt8>?, n = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &n, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let p { out.append(Bytes(UnsafeBufferPointer(start: p, count: n))) }
            }
        }
        var all = Bytes(repeating: 0, count: CMBlockBufferGetDataLength(block))
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: all.count, destination: &all) == noErr else { return [] }
        var at = 0
        while at + 4 <= all.count {
            let n = all.get16(at) << 16 | all.get16(at + 2); at += 4
            guard n > 0, at + n <= all.count else { break }
            out.append(Bytes(all[at..<(at + n)])); at += n
        }
        return out
    }
}
