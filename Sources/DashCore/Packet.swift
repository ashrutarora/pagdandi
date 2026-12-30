import Foundation

public typealias Bytes = [UInt8]

/// One field in a dash message: a type, a sub-type and its bytes.
public struct Field: Equatable, Sendable {
    public var type: UInt8, sub: UInt8, value: Bytes
    public init(_ type: UInt8, _ sub: UInt8, _ value: Bytes) { self.type = type; self.sub = sub; self.value = value }
    public init(_ type: UInt8, _ sub: UInt8, _ v: UInt8...) { self.init(type, sub, v) }
    static func short(_ type: UInt8, _ sub: UInt8, _ v: Int) -> Field { Field(type, sub, [UInt8(v >> 8 & 255), UInt8(v & 255)]) }
}

/// The dash's message format ("K1G"). Everything is big-endian.
///
/// Phone to dash: length(2) segments(2) zeros(4) 02 01 00 05 "K1G " counter(1) fields...
/// Dash to phone: length(2) segments(2) four bytes we ignore, then fields.
/// A field is type(1) sub(1) length(2) value. The phone's header counts as one segment.
public enum Packet {
    static let head: Bytes = [0, 0, 0, 0, 2, 1, 0, 5, 0x4B, 0x31, 0x47, 0x20]

    /// The two status messages were recorded with a segment count one lower than this rule gives. The dash is known
    /// to drop messages it dislikes, so those are sent exactly as recorded.
    static func segments(_ fields: [Field]) -> Int {
        fields.count >= 10 && fields[0].type == 6 && fields[0].sub == 8 ? fields.count : fields.count + 1
    }

    public static func build(_ fields: [Field], counter: UInt8 = 0) -> Bytes {
        let size = 17 + fields.reduce(0) { $0 + 4 + $1.value.count }
        precondition(size <= 0xFFFF)
        var b = Bytes(); b.reserveCapacity(size)
        b.add16(size); b.add16(segments(fields)); b += head; b.append(counter)
        for f in fields { b.append(f.type); b.append(f.sub); b.add16(f.value.count); b += f.value }
        return b
    }

    /// Reads what the dash sent. Stops at the first damaged field and never crashes.
    public static func parse(_ b: Bytes) -> [Field] {
        guard b.count >= 8 else { return [] }
        var out: [Field] = [], at = 8; let count = b.get16(2)
        while out.count < count, at + 4 <= b.count {
            let end = at + 4 + b.get16(at + 2)
            guard end <= b.count else { break }
            out.append(Field(b[at], b[at + 1], Bytes(b[(at + 4)..<end]))); at = end
        }
        return out
    }
}

extension Array where Element == UInt8 {
    mutating func add16(_ v: Int) { append(UInt8(v >> 8 & 255)); append(UInt8(v & 255)) }
    mutating func add32(_ v: UInt32) { add16(Int(v >> 16)); add16(Int(v & 0xFFFF)) }
    public func get16(_ at: Int) -> Int { Int(self[at]) << 8 | Int(self[at + 1]) }
}

/// UTF-8 cut to at most `max` bytes without splitting a letter or its vowel sign, which matters for Hindi names.
public func utf8(_ s: String, max: Int) -> Bytes {
    var out = Bytes()
    for c in s { let b = Bytes(String(c).utf8); if out.count + b.count > max { break }; out += b }
    return out
}
