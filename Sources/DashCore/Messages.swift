import Foundation

/// The arrow in the dash's own turn card. Codes come from Moto Deck's icon test on a Himalayan 450.
public enum Turn: UInt8, Sendable {
    case straight = 0x09, left = 0x14, right = 0x15, sharpLeft = 0x16, sharpRight = 0x17, slightLeft = 0x18, slightRight = 0x19
    case uTurnRight = 0x1A, uTurnLeft = 0x3D, arrive = 0x3C

    /// Roundabout with its exit number. India drives on the left, so `leftHand` picks the clockwise drawing.
    public static func roundabout(exit: Int?, leftHand: Bool = true) -> UInt8 {
        let plain: UInt8 = leftHand ? 0x0A : 0x31
        switch exit ?? 0 {
        case 1...9: return plain + UInt8(exit!)
        case 10...19: return (leftHand ? 0x3C : 0x46) + UInt8(exit!)
        default: return plain
        }
    }
}

/// What the turn card shows. Distances are in metres, `arriveAt` is minutes after midnight.
public struct Card: Equatable, Sendable {
    public var title: String, turn: UInt8, toTurn: Int, toEnd: Int, arriveAt: Int?
    public init(title: String, turn: UInt8 = Turn.straight.rawValue, toTurn: Int = 0, toEnd: Int = 0, arriveAt: Int? = nil) {
        self.title = title; self.turn = turn; self.toTurn = toTurn; self.toEnd = toEnd; self.arriveAt = arriveAt
    }
}

public struct WallClock: Sendable {
    public var hour: Int, minute: Int, second: Int
    public init(hour: Int, minute: Int, second: Int) { self.hour = hour; self.minute = minute; self.second = second }
}

/// Every message we send, as fields. Meanings are from better-dash and Open Dash (Apache-2.0).
public enum Messages {
    static let on: UInt8 = 0x55, off: UInt8 = 0xAA

    static let askKey = [Field(8, 4, 1)]
    static func sessionKey(_ locked: Bytes) -> [Field] { [Field(8, 0, locked)] }
    /// Shown on the dash as "Connected to ...".
    static func name(_ s: String) -> [Field] { [Field(1, 6, utf8(s, max: 48) + [0])] }
    /// The dash has no clock of its own in this mode. It shows what the phone last said.
    static func time(_ c: WallClock) -> [Field] { [Field(6, 6, UInt8(c.hour), UInt8(c.minute), UInt8(c.second))] }

    static let status = [Field(6, 3, on), Field(6, 4, 0xA2), Field(6, 0x0F, off), Field(6, 1, 1), Field(5, 0x4C, 0x13),
                         Field(5, 0x2D, 0, 0), Field(5, 0x1B, 0x19), Field(5, 0x21, 0x32), Field(5, 0x4D, 0x32)]

    static func opening(_ phone: String, _ c: WallClock) -> [[Field]] {
        [askKey, name(phone), time(c), [Field(5, 0x57, on)], [Field(5, 0x56, off)], [Field(6, 5, off)], [Field(5, 0x17, off)],
         [Field(0x0A, 2, off, on, 0, 0, 0, 0, 0, 0)], [Field(6, 8, 0xFF)] + status]
    }

    /// Once a second. Air temperature stays at the reference's 25 degrees, sent as 25 + 40.
    static let alive = [Field(6, 8, 1), Field(6, 0x10, 65)] + status
    static let context = [Field(5, 0x2E, 0x1E)]
    static let noFavourites = (0x2F...0x33).map { Field(5, $0, 0) }
    static let beforeStart = [Field(6, 0x0A, 0, 0)]
    static let start = [Field(6, 0x80, 0x0B)]
    static let picture = [Field(5, 0x56, on)]
    static let pictureStop = [Field(5, 0x56, off)]
    static let pictureOff = [Field(6, 5, off)]
    static let gotKeyFrame = [Field(6, 0x11, on)]
    static let gotFrame = [Field(6, 0x12, on)]
    static func pressed(_ code: UInt8) -> [Field] { [Field(6, 0x80, code)] }

    /// Metres below 1 km, tenths of a kilometre above it, which is what the dash can draw.
    static func distance(_ m: Int) -> (value: Int, unit: UInt8) {
        m < 1000 ? (max(0, m), 0x30) : (min((m + 50) / 100, 0xFFFF), 0x10)
    }

    /// Sets the destination, and keeps the picture open when repeated every second.
    static func route(_ c: Card, showing: Bool) -> [Field] {
        let t = distance(c.toTurn), e = distance(c.toEnd)
        let m = c.arriveAt.map { ($0 % 1440 + 1440) % 1440 } ?? 0
        return [Field(5, 1, utf8(c.title, max: 60) + [0]), Field(5, 2, c.turn), Field(5, 3, 0x34), .short(5, 5, 0),
                Field(5, 6, t.unit), Field(5, 7, 0x30), Field(5, 8, Bytes(String(format: "%02d%02d", m / 60, m % 60).utf8)), Field(5, 0x54, 0x30),
                .short(5, 9, e.value), Field(5, 0x46, e.unit), Field(5, 0x0A, on), Field(5, 0x0C, 4), Field(5, 0x0B, Bytes("001000".utf8)),
                Field(5, 0x55, 0x20), Field(6, 5, showing ? on : off), Field(6, 0x0D, off)]
    }

    static func turn(_ c: Card) -> [Field] {
        let t = distance(c.toTurn), e = distance(c.toEnd)
        return [Field(5, 2, c.turn), .short(5, 4, t.value), Field(5, 6, t.unit), .short(5, 9, e.value), Field(5, 0x46, e.unit),
                Field(5, 0x0A, on), Field(6, 5, on), Field(6, 0x0D, off)]
    }

    static func song(_ title: String, _ album: String, _ artist: String) -> [Field] {
        [Field(5, 0x0D, utf8(title, max: 20) + [0] + utf8(album, max: 20) + [0] + utf8(artist, max: 20))]
    }
    static func caller(_ name: String?) -> [Field] { [Field(5, 0x22, utf8(name ?? "", max: 20) + [0])] }
}
