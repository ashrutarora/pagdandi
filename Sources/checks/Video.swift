import CoreGraphics
import CoreMedia
import CoreVideo
import DashCore
import DashLink
import Foundation
import VideoToolbox

/// Rebuilds pictures from network packets, as a decoder would.
struct Joiner {
    var units: [Bytes] = [], part: Bytes = []
    mutating func take(_ p: Bytes) -> [Bytes]? {
        if p[12] & 0x1F == 28 {
            if p[13] & 0x80 != 0 { part = [p[12] & 0xE0 | p[13] & 0x1F] }
            part += p[14...]; if p[13] & 0x40 != 0 { units.append(part) }
        } else { units.append(Bytes(p[12...])) }
        guard p[1] & 0x80 != 0 else { return nil }
        defer { units = [] }; return units
    }
}

func video() {
    func unit(_ type: UInt8, _ n: Int) -> Bytes { [0x60 | type] + (1..<n).map { _ in UInt8.random(in: 1...255) } }
    let sps: Bytes = [0x67, 0x42, 0xC0, 0x29, 1, 2], pps: Bytes = [0x68, 9, 8], key = unit(5, 6001), small = unit(1, 900), mark: Bytes = [0, 0, 0, 1]
    var v = VideoPackets(sequence: 0xFFFE, source: 7, clockStart: .max - 4), j = Joiner()
    check(v.packets([small], timeMs: 0).isEmpty, "nothing before the settings")
    let a = v.packets([[9, 16], sps, pps, [6, 5, 4], key], timeMs: 250)
    check(a.allSatisfy { $0.count <= 1392 } && a.enumerated().allSatisfy { $1.get16(2) == (0xFFFE + $0) & 0xFFFF && ($1[1] >= 128) == ($0 == a.count - 1) }, "packet sizes, order and end mark")
    var whole: [Bytes]?; for p in a { whole = j.take(p) ?? whole }
    check(whole == [[0x67, 0x42, 0, 0x29, 1, 2] + mark + pps + mark + key], "key frame survives the trip")
    check(v.packets([small], timeMs: 500).map { Bytes($0[12...]) } == [small], "small frame survives the trip")

    // Apple's encoder, our packets, then Apple's decoder: does the picture come back?
    guard let e = Encoder(), let pool = e.pool else { return check(false, "encoder starts") }
    var frames: [[Bytes]] = []; let lock = NSLock()
    for i in 0..<12 {
        var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b); draw(b!, i)
        e.encode(b!) { u in lock.lock(); frames.append(u); lock.unlock() }
    }
    e.finish()
    var send = VideoPackets(), join = Joiner(), back: [[Bytes]] = [], sent = 0
    for (i, f) in frames.enumerated() { for p in send.packets(f, timeMs: i * 250) { sent += p.count; if let u = join.take(p) { back.append(u) } } }
    check(back.count == 12, "every frame is sent", "\(back.count)")
    let head = back.first?.first ?? []; print("settings start with", hex(Bytes(head.prefix(4))), "| \(sent * 8 / 3 / 1000) kbit/s | one unit per frame:", back.allSatisfy { $0.count == 1 })
    check(head.first.map { $0 & 0x1F } == 7 && head.dropFirst().starts(with: [0x42, 0x00, 0x29]), "settings have the shape the dash waits for", hex(Bytes(head.prefix(4))))
    check(back.allSatisfy { $0.count == 1 }, "one unit per picture", "\(back.map(\.count))")
    check((0..<12).allSatisfy { ((back[$0].first?.first ?? 0) & 0x1F == 7) == ($0 % 4 == 0) }, "a key frame every second")
    let seen = decode(back); check(seen.count == 12 && seen.enumerated().allSatisfy { $0.offset == $0.element }, "Apple's decoder shows the same pictures", "\(seen)")
}

/// A white block whose position says which frame it is.
func draw(_ b: CVPixelBuffer, _ i: Int) {
    CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
    let g = CGContext(data: CVPixelBufferGetBaseAddress(b), width: Picture.width, height: Picture.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b),
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    g.setFillColor(CGColor(red: 0.1, green: 0.15, blue: 0.2, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: 526, height: 300))
    g.setFillColor(CGColor(gray: 1, alpha: 1)); g.fill(CGRect(x: i * 40, y: 100, width: 40, height: 100))
}

func decode(_ frames: [[Bytes]]) -> [Int] {
    var format: CMVideoFormatDescription?, session: VTDecompressionSession?, out: [Int] = []
    for f in frames {
        var parts: [Bytes] = []; let all = f[0]; var from = 0, i = 0
        while i + 4 <= all.count, all[0] & 0x1F == 7 { if all[i] == 0, all[i + 1] == 0, all[i + 2] == 0, all[i + 3] == 1 { parts.append(Bytes(all[from..<i])); from = i + 4; i += 4; if parts.count == 2 { break } } else { i += 1 } }
        parts.append(Bytes(all[from...]))
        if parts.count == 3 {
            parts[0].withUnsafeBufferPointer { s in parts[1].withUnsafeBufferPointer { p in
                _ = CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: 2, parameterSetPointers: [s.baseAddress!, p.baseAddress!], parameterSetSizes: [s.count, p.count], nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            } }
            if session == nil, let format { VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA] as CFDictionary, outputCallback: nil, decompressionSessionOut: &session) }
        }
        guard let session, let format else { continue }
        let n = parts.last!.count; let d: Bytes = [UInt8(n >> 24 & 255), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)] + parts.last!
        var block: CMBlockBuffer?, sample: CMSampleBuffer?, size = d.count
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: d.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: d.count, flags: 0, blockBufferOut: &block)
        CMBlockBufferReplaceDataBytes(with: d, blockBuffer: block!, offsetIntoDestination: 0, dataLength: d.count)
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample!, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            guard status == noErr, let image else { return }
            CVPixelBufferLockBaseAddress(image, .readOnly); defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            let row = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self) + 150 * CVPixelBufferGetBytesPerRow(image)
            out.append((0..<13).max { row[($0 * 40 + 20) * 4 + 1] < row[($1 * 40 + 20) * 4 + 1] }!)
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
    }
    return out
}
