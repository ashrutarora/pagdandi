import CoreVideo
import DashCore
import Foundation

/// Keeps the dash connected: control messages, the moving picture, and trying again after a drop.
/// Everything runs on one queue with plain timers, because those keep going while the iPhone is locked.
public final class DashSession {
    public struct Ports: Sendable {
        public var host = "192.168.1.1", from: UInt16 = 2000, control: UInt16 = 2000, listen: UInt16 = 2002, video = Picture.port, wifi: String? = "en0"
        public init() {}
    }
    public enum Status: Equatable, Sendable { case off, searching, pairing, showing, wrongName, noWifi }

    /// Called on the session's queue, four times a second while the picture is open.
    public var draw: (CGContext) -> Void = { _ in }
    public var onStatus: (Status) -> Void = { _ in }
    public var onStick: (Conversation.Stick) -> Void = { _ in }

    private let queue = DispatchQueue(label: "dash", qos: .userInitiated), ports: Ports
    private var out: Int32 = -1, input: Int32 = -1, video: Int32 = -1, reader: DispatchSourceRead?, clock: DispatchSourceTimer?
    private var talk: Conversation?, encoder: Encoder?, packets = VideoPackets(), wifi = "", phone = "", began = DispatchTime.now(), nextPicture = 0, retryAt: Int?, status = Status.off
    private var card = Card(title: "Pagdandi"), song: (title: String, album: String, artist: String)?, caller: String?
    public private(set) var picturesSent = 0

    public init(ports: Ports = Ports()) { self.ports = ports }

    public func start(wifi: String, phone: String) { queue.async { self.halt(); self.wifi = wifi; self.phone = phone; self.open() } }
    public func stop() { queue.sync { self.halt(); self.set(.off) } }
    public func show(card: Card) { queue.async { self.card = card; self.talk?.card = card } }
    public func show(song: (title: String, album: String, artist: String)?) { queue.async { self.song = song; self.talk?.song = song } }
    public func show(caller: String?) { queue.async { self.caller = caller; self.talk?.caller = caller } }

    private var now: Int { Int((DispatchTime.now().uptimeNanoseconds - began.uptimeNanoseconds) / 1_000_000) }
    private func set(_ s: Status) { if s != status { status = s; onStatus(s) } }

    private func open() {
        began = .now(); retryAt = 0
        let t = DispatchSource.makeTimerSource(queue: queue); t.schedule(deadline: .now(), repeating: .milliseconds(25), leeway: .milliseconds(5)); t.setEventHandler { [weak self] in self?.tick() }; clock = t; t.resume()
    }

    private func connect() -> Bool {
        close()
        input = socket(port: ports.listen); out = socket(port: ports.from); video = socket(port: 0)
        guard input >= 0, out >= 0, video >= 0 else { close(); return false }
        // Listening comes first: the dash answers at once.
        let fd = input, r = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        r.setEventHandler { [weak self] in
            var b = Bytes(repeating: 0, count: 2048)
            while true { let n = recv(fd, &b, b.count, 0); if n <= 0 { break }; self?.heard(Bytes(b[0..<n])) }
        }
        r.setCancelHandler { Darwin.close(fd) }; reader = r; r.resume()
        let c = Conversation(wifi: wifi, phone: phone, lock: DashKey.lock, random: DashKey.random) { let d = Calendar.current.dateComponents([.hour, .minute, .second], from: Date()); return WallClock(hour: d.hour!, minute: d.minute!, second: d.second!) }
        c.card = card; c.song = song; c.caller = caller; c.onStick = { [weak self] in self?.onStick($0) }
        talk = c; packets = VideoPackets(); encoder = nil; nextPicture = 0; send(c.start(now)); return true
    }

    private func heard(_ b: Bytes) { if let t = talk { send(t.heard(b, now)); follow(t) } }

    private func tick() {
        let n = now
        if let r = retryAt { guard n >= r else { return }; retryAt = nil; if !connect() { set(.noWifi); retryAt = n + 3000; return } }
        guard let t = talk else { return }
        send(t.due(n)); follow(t)
        if t.state == .showing, n >= nextPicture { nextPicture = max(nextPicture + 1000 / Picture.fps, n - 100); picture(n) }
    }

    private func follow(_ t: Conversation) {
        switch t.state {
        case .showing: set(.showing)
        case .pairing: if status != .wrongName, status != .noWifi { set(.searching) }
        case .opening: set(.pairing)
        case .lost: set(t.problem == .refused ? .wrongName : .searching); talk = nil; close(); retryAt = now + (t.problem == .refused ? 10_000 : 1500)
        case .idle: break
        }
    }

    private func picture(_ n: Int) {
        if encoder == nil { encoder = Encoder() }
        var made: CVPixelBuffer?
        guard let e = encoder, let pool = e.pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let b = made else { encoder = nil; return }
        CVPixelBufferLockBaseAddress(b, [])
        if let g = CGContext(data: CVPixelBufferGetBaseAddress(b), width: Picture.width, height: Picture.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) { draw(g) }
        CVPixelBufferUnlockBaseAddress(b, [])
        e.encode(b) { [weak self] units in self?.queue.async {
            guard let self, self.encoder === e else { return }
            if units.isEmpty { self.encoder = nil; return } // the system can take the encoder away; make a new one
            for p in self.packets.packets(units, timeMs: n) { self.send(p, self.video, self.ports.video) }
            self.picturesSent += 1
        } }
    }

    private func halt() { clock?.cancel(); clock = nil; if let t = talk { send(t.stop()) }; talk = nil; close(); encoder = nil }
    private func close() { if let r = reader { r.cancel(); reader = nil } else if input >= 0 { Darwin.close(input) }; if out >= 0 { Darwin.close(out) }; if video >= 0 { Darwin.close(video) }; input = -1; out = -1; video = -1 }

    private func socket(port: UInt16) -> Int32 {
        let s = Darwin.socket(AF_INET, SOCK_DGRAM, 0); guard s >= 0 else { return -1 }
        var yes: Int32 = 1; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, 4); setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4); _ = fcntl(s, F_SETFL, O_NONBLOCK)
        // Stay on Wi-Fi. The dash has no internet, so the iPhone would rather use mobile data.
        if let w = ports.wifi { var i = if_nametoindex(w); if i != 0 { setsockopt(s, IPPROTO_IP, IP_BOUND_IF, &i, 4) } }
        var a = address(port, INADDR_ANY.bigEndian)
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        if ok != 0 { Darwin.close(s); return -1 }
        return s
    }
    private func address(_ port: UInt16, _ ip: in_addr_t) -> sockaddr_in { var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = ip; return a }
    private func send(_ all: [Bytes]) { for b in all { send(b, out, ports.control) } }
    private func send(_ b: Bytes, _ s: Int32, _ port: UInt16) {
        guard s >= 0 else { return }
        var a = address(port, inet_addr(ports.host))
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s, b, b.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    }
}
