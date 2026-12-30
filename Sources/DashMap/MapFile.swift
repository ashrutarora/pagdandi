import Bytework
import Foundation

public struct TileID: Hashable, Sendable {
    public var z: Int, x: Int, y: Int
    public init(_ z: Int, _ x: Int, _ y: Int) { self.z = z; self.x = x; self.y = y }

    /// The order tiles are stored in: along a Hilbert curve, one zoom level after another.
    var number: UInt64 {
        var n = ((UInt64(1) << (2 * UInt64(z))) - 1) / 3, x = x, y = y, s = (1 << z) >> 1
        while s > 0 {
            let rx = x & s > 0 ? 1 : 0, ry = y & s > 0 ? 1 : 0
            n += UInt64(s) * UInt64(s) * UInt64(3 * rx ^ ry)
            if ry == 0 { if rx == 1 { x = s - 1 - (x & (s - 1)); y = s - 1 - (y & (s - 1)) } else { x &= s - 1; y &= s - 1 }; swap(&x, &y) }
            else { x &= s - 1; y &= s - 1 }
            s >>= 1
        }
        return n
    }
}

/// A PMTiles (version 3) file on the phone. Opened by mapping it, so even a large region takes little memory.
public final class MapFile {
    private struct Entry { var id: UInt64, offset: Int, length: Int, run: Int }
    private let data: Data, leafAt: Int, tilesAt: Int
    private let root: [Entry]
    private var leaves: [Int: [Entry]] = [:]
    public let maxZoom: Int, minZoom: Int
    /// West, south, east, north.
    public let bounds: (w: Double, s: Double, e: Double, n: Double)

    public init?(_ url: URL) {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 127, d.prefix(7) == Data("PMTiles".utf8), d[7] == 3 else { return nil }
        func n(_ at: Int) -> Int { (0..<8).reduce(0) { $0 | Int(d[at + $1] & ($1 == 7 ? 0x7F : 0xFF)) << (8 * $1) } }
        func p(_ at: Int) -> Double { Double(Int32(bitPattern: (0..<4).reduce(UInt32(0)) { $0 | UInt32(d[at + $1]) << (8 * UInt32($1)) })) / 1e7 }
        guard d[97] == 2, d[98] == 2, d[99] == 1, let r = Self.slice(d, n(8), n(16)).flatMap(gunzip).flatMap(Self.entries) else { return nil }
        data = d; root = r; leafAt = n(40); tilesAt = n(56); minZoom = Int(d[100]); maxZoom = Int(d[101]); bounds = (p(102), p(106), p(110), p(114))
    }

    public func tile(_ t: TileID) -> Data? {
        let id = t.number; var list = root
        for _ in 0..<4 {
            guard let e = Self.find(list, id) else { return nil }
            if e.run > 0 { return id < e.id + UInt64(e.run) ? Self.slice(data, tilesAt + e.offset, e.length).flatMap(gunzip) : nil }
            if let l = leaves[e.offset] { list = l; continue }
            guard let l = Self.slice(data, leafAt + e.offset, e.length).flatMap(gunzip).flatMap(Self.entries) else { return nil }
            if leaves.count > 64 { leaves.removeAll() }
            leaves[e.offset] = l; list = l
        }
        return nil
    }

    private static func slice(_ d: Data, _ at: Int, _ n: Int) -> Data? { at >= 0 && n > 0 && at <= d.count - n ? d.subdata(in: at..<(at + n)) : nil }

    private static func find(_ l: [Entry], _ id: UInt64) -> Entry? {
        var lo = 0, hi = l.count
        while lo < hi { let m = (lo + hi) / 2; if l[m].id <= id { lo = m + 1 } else { hi = m } }
        return lo > 0 ? l[lo - 1] : nil
    }

    private static func entries(_ d: Data) -> [Entry]? {
        var r = Reader(d); guard let c = r.varint(), c > 0, c <= UInt64(d.count) else { return nil }
        var out = [Entry](repeating: Entry(id: 0, offset: 0, length: 0, run: 0), count: Int(c)), id: UInt64 = 0
        for i in out.indices { guard let v = r.varint() else { return nil }; id &+= v; out[i].id = id }
        for i in out.indices { guard let v = r.varint() else { return nil }; out[i].run = Int(truncatingIfNeeded: v) }
        for i in out.indices { guard let v = r.varint(), v < 1 << 31 else { return nil }; out[i].length = Int(v) }
        for i in out.indices {
            guard let v = r.varint(), v < 1 << 48 else { return nil }
            if v == 0 { guard i > 0 else { return nil }; out[i].offset = out[i - 1].offset + out[i - 1].length } else { out[i].offset = Int(v) - 1 }
        }
        return out
    }
}
