import Foundation

/// The picture the dash expects. Its decoder is tuned to these numbers.
public enum Picture { public static let width = 526, height = 300, fps = 4, port: UInt16 = 5000 }

/// Turns H.264 units into the network packets the dash accepts. Three habits of this dash: every key frame
/// carries its settings (SPS and PPS) inside the same unit, small units are never grouped, extras are left out.
public struct VideoPackets {
    public static let limit = 1380
    private var sequence: UInt16, sps: Bytes?, pps: Bytes?
    private let source: UInt32, clockStart: UInt32

    public init(sequence: UInt16 = .random(in: 0...(.max)), source: UInt32 = .random(in: 0...(.max)), clockStart: UInt32 = .random(in: 0...(.max))) {
        self.sequence = sequence; self.source = source; self.clockStart = clockStart
    }

    /// `units` is one encoded picture, without start codes. Returns nothing until the settings have arrived.
    public mutating func packets(_ units: [Bytes], timeMs: Int) -> [Bytes] {
        var send: [Bytes] = []; let mark: Bytes = [0, 0, 0, 1]
        for u in units {
            guard let head = u.first else { continue }
            switch head & 0x1F {
            case 7: sps = Self.stockShape(u)
            case 8: pps = u
            case 5: if let s = sps, let p = pps { send.append(s + mark + p + mark + u) }
            case 1...4: if sps != nil, pps != nil { send.append(u) }
            default: break
            }
        }
        let stamp = clockStart &+ UInt32(truncatingIfNeeded: timeMs * 90); var out: [Bytes] = []
        for (i, u) in send.enumerated() {
            let final = i == send.count - 1
            if u.count <= Self.limit { out.append(wrap(u[...], final, stamp)); continue }
            var at = 1
            while at < u.count {
                let end = min(at + Self.limit - 2, u.count)
                let flags: UInt8 = (at == 1 ? 0x80 : 0) | (end == u.count ? 0x40 : 0)
                out.append(wrap(([u[0] & 0xE0 | 28, flags | u[0] & 0x1F] + u[at..<end])[...], final && end == u.count, stamp)); at = end
            }
        }
        return out
    }

    private mutating func wrap(_ body: ArraySlice<UInt8>, _ last: Bool, _ stamp: UInt32) -> Bytes {
        var b = Bytes(); b.reserveCapacity(12 + body.count)
        b.append(0x80); b.append(last ? 0x80 | 96 : 96); b.add16(Int(sequence)); b.add32(stamp); b.add32(source); b += body
        sequence &+= 1
        return b
    }

    /// The dash waits forever unless the settings start 67 42 00 29. Encoders often write C0 for 00, which does
    /// not change how the picture is decoded. Apple's encoder writes 27 for 67; Moto Deck sends that and works, so it stays.
    static func stockShape(_ s: Bytes) -> Bytes {
        guard s.count > 3, s[1] == 0x42, s[3] == 0x29 else { return s }
        var o = s; o[2] = 0; return o
    }
}
