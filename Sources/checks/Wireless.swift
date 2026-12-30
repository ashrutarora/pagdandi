import CoreGraphics
import DashCore
import DashLink
import Foundation

/// The pretend dash again, this time on real network sockets inside this computer.
final class FakeDashOnNet {
    let dash: FakeDash, control: Int32, video: Int32; var pictures: [[Bytes]] = [], on = true, joiner = Joiner(), beat = 0
    init(_ wifi: String) {
        dash = FakeDash(wifi)
        func open(_ port: UInt16) -> Int32 { let s = socket(AF_INET, SOCK_DGRAM, 0); var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1"); var size: Int32 = 1 << 20; setsockopt(s, SOL_SOCKET, SO_RCVBUF, &size, 4)
            _ = fcntl(s, F_SETFL, O_NONBLOCK); let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, 16) } }; precondition(ok == 0); return s }
        control = open(42000); video = open(45000)
    }
    func say(_ b: Bytes) { var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = UInt16(42002).bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1"); _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(control, b, b.count, 0, $0, 16) } } }
    func run(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds); var b = Bytes(repeating: 0, count: 3000)
        while Date() < end {
            while true { let n = recv(control, &b, b.count, 0); if n <= 0 { break }; if on { dash.hear(Bytes(b[0..<n])).forEach(say) } }
            while true { let n = recv(video, &b, b.count, 0); if n <= 0 { break }; if on, let u = joiner.take(Bytes(b[0..<n])) { pictures.append(u); say(dash.say(Field(9, 4, 0x55))) } }
            beat += 1; if on, beat % 200 == 0 { say(dash.say(Field(1, 1, 0))) }
            usleep(5000)
        }
    }
}

func wireless() {
    var p = DashSession.Ports(); p.host = "127.0.0.1"; p.wifi = nil; p.from = 42001; p.control = 42000; p.listen = 42002; p.video = 45000
    let d = FakeDashOnNet("RE_TEST_260101"), s = DashSession(ports: p); var states: [DashSession.Status] = [], sticks = 0, frame = 0; let lock = NSLock()
    s.onStatus = { x in lock.lock(); states.append(x); lock.unlock() }; s.onStick = { _ in sticks += 1 }
    s.draw = { g in g.setFillColor(CGColor(gray: 0.1, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: 526, height: 300)); g.setFillColor(CGColor(gray: 1, alpha: 1)); g.fill(CGRect(x: frame % 13 * 40, y: 100, width: 40, height: 100)); frame += 1 }
    s.start(wifi: "RE_TEST_260101", phone: "iPhone"); d.run(6)
    check(states == [.searching, .pairing, .showing], "connects over the network", "\(states)")
    check((14...20).contains(d.pictures.count), "four pictures a second", "\(d.pictures.count)")
    let seen = decode(d.pictures); check(seen.count == d.pictures.count && seen.enumerated().allSatisfy { $0.element == $0.offset % 13 }, "pictures arrive whole and in order", "\(seen)")
    d.say(d.dash.say(Field(9, 0, 0x18))); d.run(0.2); check(sticks == 1, "joystick over the network")
    // Switch the bike off for a while, then on again.
    d.on = false; d.run(12); d.on = true; d.dash.starts = 0; d.dash.paired = false; d.pictures = []; states = []; d.run(9)
    check(states.last == .showing && d.pictures.count > 8 && d.pictures.first?.first?.first.map { $0 & 0x1F } == 7, "comes back by itself", "\(states) \(d.pictures.count)")
    d.dash.seen = []; s.stop(); d.run(0.3); check(d.dash.seen.suffix(2) == [Field(5, 0x56, 0xAA), Field(6, 5, 0xAA)], "says goodbye", "\(d.dash.seen.suffix(3))")
}
