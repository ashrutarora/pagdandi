import Foundation

/// The conversation with the dash. No sockets and no clock inside, so every timing can be tested.
///
/// The app must listen on UDP 2002 before starting, send whatever `start`, `heard` and `due` return
/// from UDP 2000 to port 2000 of the dash, and call `due` about every 50 ms. Times are in milliseconds.
public final class Conversation {
    public enum State: Sendable { case idle, pairing, opening, showing, lost }
    public enum Stick: UInt8, Sendable { case right = 0x13, left = 0x14, down = 0x15, press = 0x18 }
    /// `refused` usually means the Wi-Fi name is wrong: the dash compares it with its own.
    public enum Problem: Sendable { case noAnswer, refused, wentQuiet }
    /// Locks a message with the dash's public key (modulus, exponent).
    public typealias Lock = (_ message: Bytes, _ modulus: Bytes, _ exponent: Bytes) -> Bytes?

    public private(set) var state = State.idle
    public private(set) var problem: Problem?
    public var card = Card(title: "Pagdandi")
    public var song: (title: String, album: String, artist: String)?
    public var caller: String? { didSet { if oldValue != nil, caller == nil { clearCaller = true } } }
    public var onStick: (Stick) -> Void = { _ in }

    private let wifi: String, phone: String, lock: Lock, random: (Int) -> Bytes, clock: () -> WallClock
    private var queue: [(at: Int, fields: [Field])] = []
    private var counter: UInt8 = 0, modulus: Bytes?, exponent: Bytes?, keySent = false, refusals = 0, clearCaller = false
    private var began = 0, lastHeard = 0, nextAlive = 0, nextTime = 0, nextPicture = 0, nextCard = 0, nextAsk = 0

    public static let pairLimit = 15_000, quietLimit = 10_000

    public init(wifi: String, phone: String, lock: @escaping Lock, random: @escaping (Int) -> Bytes, clock: @escaping () -> WallClock) {
        self.wifi = wifi; self.phone = phone; self.lock = lock; self.random = random; self.clock = clock
    }

    public func start(_ now: Int) -> [Bytes] {
        modulus = nil; exponent = nil; keySent = false; refusals = 0; problem = nil; clearCaller = false
        began = now; lastHeard = now; state = .pairing; nextAlive = now + 1000; nextTime = now + 30_000; nextAsk = now + 3000
        queue = Messages.opening(phone, clock()).enumerated().map { (now + $0.offset * 20, $0.element) }
        return due(now)
    }

    /// Ends cleanly so the dash goes back to its own home screen.
    public func stop() -> [Bytes] {
        let open = state == .opening || state == .showing
        queue = []; state = .idle
        return open ? [pack(Messages.pictureStop), pack(Messages.pictureOff)] : []
    }

    public func heard(_ message: Bytes, _ now: Int) -> [Bytes] {
        guard state != .idle, state != .lost else { return [] }
        var out: [Bytes] = []; let fields = Packet.parse(message)
        if !fields.isEmpty { lastHeard = now }
        for f in fields {
            switch (f.type, f.sub) {
            case (7, _): pairing(f, now, &out)
            case (9, 6) where f.value.first == 0x55: out.append(pack(Messages.gotKeyFrame))
            case (9, 4) where f.value.first == 0x55: out.append(pack(Messages.gotFrame))
            case (9, 0):
                guard let code = f.value.last else { continue }
                out.append(pack(Messages.pressed(code)))
                if let s = Stick(rawValue: code) { onStick(s) }
            default: break
            }
        }
        return out
    }

    public func due(_ now: Int) -> [Bytes] {
        guard state != .idle, state != .lost else { return [] }
        if state == .pairing, now - began > Self.pairLimit { return lose(.noAnswer) }
        if state != .pairing, now - lastHeard > Self.quietLimit { return lose(.wentQuiet) }
        var out: [Bytes] = []
        while let first = queue.first, first.at <= now { out.append(pack(first.fields)); queue.removeFirst() }
        // A dash that is still waking up misses the first question, so ask again until it answers.
        if state == .pairing, modulus == nil, !keySent, now >= nextAsk { nextAsk = now + 3000; if now > began { out.append(pack(Messages.askKey)); out.append(pack(Messages.name(phone))) } }
        if state == .opening, queue.isEmpty { state = .showing; nextPicture = now; nextCard = now + 1000 }
        if now >= nextAlive { out.append(pack(Messages.alive)); nextAlive = now + 1000 }
        if now >= nextTime { out.append(pack(Messages.time(clock()))); nextTime = now + 30_000 }
        guard state == .showing else { return out }
        if now >= nextPicture { out.append(pack(Messages.picture)); nextPicture = now + 250 }
        if now >= nextCard {
            out.append(pack(Messages.route(card, showing: true))); out.append(pack(Messages.turn(card)))
            if let s = song { out.append(pack(Messages.song(s.title, s.album, s.artist))) }
            if caller != nil || clearCaller { out.append(pack(Messages.caller(caller))); clearCaller = false }
            nextCard = now + 1000
        }
        return out
    }

    private func pairing(_ f: Field, _ now: Int, _ out: inout [Bytes]) {
        guard state == .pairing else { return }
        switch f.sub {
        case 0: modulus = f.value
        case 3: exponent = f.value
        case 1:
            if f.value.first == 1 { if keySent { open(now) }; return }
            refusals += 1
            if refusals > 5 { _ = lose(.refused); return }
            modulus = nil; exponent = nil; keySent = false; out.append(pack(Messages.askKey)); return
        default: return
        }
        guard !keySent, let m = modulus, let e = exponent else { return }
        if let locked = lock(Bytes(wifi.utf8) + random(32), m, e), locked.count == 128 { keySent = true; out.append(pack(Messages.sessionKey(locked))) }
        else { modulus = nil; exponent = nil }
    }

    /// The order the dash needs before it opens its picture. The start message goes out exactly once.
    private func open(_ now: Int) {
        state = .opening; queue = []; var t = now
        func add(_ gap: Int, _ m: [Field]) { queue.append((t, m)); t += gap }
        add(40, Messages.context); add(40, Messages.noFavourites); add(100, Messages.route(card, showing: false))
        for _ in 0..<3 { add(500, Messages.route(card, showing: false)) }
        add(60, Messages.picture); add(10, Messages.beforeStart); add(40, Messages.start); add(0, Messages.route(card, showing: true))
    }

    private func lose(_ p: Problem) -> [Bytes] { problem = p; state = .lost; queue = []; return [] }
    private func pack(_ f: [Field]) -> Bytes { defer { counter &+= 1 }; return Packet.build(f, counter: counter) }
}
