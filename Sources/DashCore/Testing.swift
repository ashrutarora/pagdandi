/// Messages by name, so the checks can compare them with recorded bytes.
public enum Recorded {
    public static func opening(_ phone: String, _ c: WallClock) -> [Bytes] { Messages.opening(phone, c).map { Packet.build($0) } }
    public static let alive = Packet.build(Messages.alive), context = Packet.build(Messages.context), noFavourites = Packet.build(Messages.noFavourites)
    public static let start = Packet.build(Messages.start), gotKeyFrame = Packet.build(Messages.gotKeyFrame)
    public static func route(_ c: Card, showing: Bool) -> Bytes { Packet.build(Messages.route(c, showing: showing)) }
}
