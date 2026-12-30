import Foundation
import zlib

/// Unpacks gzip or zlib data. Gives nil when damaged.
package func gunzip(_ d: Data) -> Data? {
    var s = z_stream(); guard inflateInit2_(&s, 47, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
    defer { inflateEnd(&s) }
    var out = Data(), chunk = [UInt8](repeating: 0, count: 65_536)
    return d.withUnsafeBytes { (p: UnsafeRawBufferPointer) -> Data? in
        s.next_in = UnsafeMutablePointer(mutating: p.bindMemory(to: UInt8.self).baseAddress); s.avail_in = UInt32(d.count)
        while true {
            let r = chunk.withUnsafeMutableBufferPointer { b -> Int32 in s.next_out = b.baseAddress; s.avail_out = 65_536; return inflate(&s, Z_NO_FLUSH) }
            out.append(contentsOf: chunk[0..<(65_536 - Int(s.avail_out))])
            if r == Z_STREAM_END { return out }
            if r != Z_OK || out.count > 50_000_000 { return nil }
        }
    }
}

/// Reads protocol buffer basics. Every read is checked, so a damaged file gives nil and not a crash.
package struct Reader {
    package let b: [UInt8]; package var at: Int, end: Int
    package init(_ d: Data) { b = [UInt8](d); at = 0; end = b.count }
    package init(_ b: [UInt8], _ r: Range<Int>) { self.b = b; at = r.lowerBound; end = r.upperBound }
    package var more: Bool { at < end }

    package mutating func varint() -> UInt64? {
        var v: UInt64 = 0, shift: UInt64 = 0
        while at < end, shift < 64 { let c = b[at]; at += 1; v |= UInt64(c & 0x7F) << shift; if c < 128 { return v }; shift += 7 }
        return nil
    }
    package mutating func range() -> Range<Int>? {
        guard let n = varint(), n <= UInt64(end - at) else { return nil }
        defer { at += Int(n) }; return at..<(at + Int(n))
    }
    package mutating func skip(_ wire: UInt64) -> Bool {
        switch wire {
        case 0: return varint() != nil
        case 1: at += 8
        case 2: return range() != nil
        case 5: at += 4
        default: return false
        }
        return at <= end
    }
}
