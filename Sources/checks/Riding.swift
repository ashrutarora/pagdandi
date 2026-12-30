import DashCore
import Foundation
import PagdandiApp
import Roads

func sharing() {
    func p(_ s: String, _ la: Double, _ lo: Double, _ n: String?, _ what: String) { check(SharedPlace.read(s) == .point(Point(la, lo), name: n), what, "\(String(describing: SharedPlace.read(s)))") }
    p("https://www.google.com/maps/place/Rohtang+Pass/@32.36,77.24,15z/data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d32.3716!4d77.2466", 32.3716, 77.2466, "Rohtang Pass", "Google place link uses the pin")
    p("Look https://www.google.com/maps/dir/?api=1&destination=12.97%2C77.59", 12.97, 77.59, nil, "Google directions link")
    p("https://maps.apple.com/?ll=34.16,77.58&q=Leh", 34.16, 77.58, "Leh", "Apple link")
    p("geo:0,0?q=15.5,73.8(Goa)", 15.5, 73.8, nil, "geo link"); p("12.9716, 77.5946", 12.9716, 77.5946, nil, "plain numbers")
    check(SharedPlace.read("https://maps.app.goo.gl/abc") == .follow(URL(string: "https://maps.app.goo.gl/abc")!), "short link")
    check(SharedPlace.read("https://www.google.com/maps/place/Nandi+Hills") == .words("Nandi Hills") && SharedPlace.read("https://evil.example/?q=1.0,2.0") == nil, "name only, and unknown sites")
}

/// A downloaded file must unpack exactly, and a cut-off one must be refused.
func unpacking() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pagdandi-check-\(getpid())"); try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
    let whole = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 / 7 ^ $0 / 1000) }), packed = try! (whole as NSData).compressed(using: .lzfse) as Data
    let a = dir.appendingPathComponent("a.lzfse"), to = dir.appendingPathComponent("a.roads")
    try! packed.write(to: a); check(Library.place(a, to, whole.count, packed: true) && (try? Data(contentsOf: to)) == whole, "unpacks a download")
    try! packed.prefix(packed.count / 2).write(to: a); check(!Library.place(a, to, whole.count, packed: true) && (try? Data(contentsOf: to)) == whole, "refuses a cut-off download and keeps the old file")
}

/// Rides planned routes on real map data. Needs a road file: swift run checks <northern.roads>
func riding(_ f: RoadFile) {
    let r = Router(f), manali = Point(32.2432, 77.1892), leh = Point(34.1642, 77.5848)
    guard let w = try? r.route(manali, leh) else { return check(false, "Manali to Leh") }
    check((400_000...490_000).contains(w.metres) && metres(w.track.points[0], manali) < 60 && metres(w.track.points.last!, leh) < 60, "Manali to Leh", "\(w.metres)")
    let gap = zip(w.track.points, w.track.points.dropFirst()).max { metres($0.0, $0.1) < metres($1.0, $1.1) }!
    print("longest straight piece", Int(metres(gap.0, gap.1)), "m at", gap.0)
    check(abs(w.secondsLeft(from: 0) - w.seconds) < 1 && w.secondsLeft(from: w.metres) < 1, "time left")

    // Ride across Delhi with a shaky GPS and listen.
    let a = Point(28.6315, 77.2167), b = Point(28.5562, 77.1)
    guard let d = try? r.route(a, b) else { return check(false, "across Delhi") }
    let g = Guide(d); var said: [String] = [], rerouted = 0, worst = 0.0, now = Set<UInt8>(), x = 0.0, t = 0.0
    while x < d.metres { let p = d.track.at(x), q = d.track.at(x + 5), u = g.update(.init(at: Point(p.lat + .random(in: -8e-5...8e-5), p.lon + .random(in: -8e-5...8e-5)), speed: 11, course: bearing(p, q), accuracy: 10, time: t), minute: 600)
        said += u.say; if u.needsRoute { rerouted += 1 }; worst = max(worst, abs(u.done - x)); if u.card.toTurn < 30 { now.insert(u.card.turn) }; x += 11; t += 1 }
    check(rerouted == 0 && worst < 60, "stays on the route", "\(rerouted) \(worst)")
    check(said.last == "You have arrived" && said.count >= d.steps.count && said.count < d.steps.count * 4, "speaks about the right amount", "\(said.count) for \(d.steps.count)"); print(said.prefix(6).joined(separator: "\n"))

    if let v = try? r.route(a, through: [Point(28.6129, 77.2295), b]) {
        check(v.stops.count == 2 && abs(v.stops[1] - v.metres) < 1 && metres(v.track.at(v.stops[0]), Point(28.6129, 77.2295)) < 400 && v.steps.filter { $0.turn == 0x3C }.count == 2 && zip(v.steps, v.steps.dropFirst()).allSatisfy { $0.at <= $1.at }, "a stop on the way", "\(v.stops)")
    } else { check(false, "a stop on the way") }

    // Miss a turn: leave the line and keep going straight.
    let h = Guide(d); var asked: Double?; let turn = d.steps[3].at, way = bearing(d.track.at(turn - 30), d.track.at(turn - 5)) * .pi / 180
    for s in 0..<60 { let e = Double(s) * 11 - 200, c = d.track.at(turn), p = e < 0 ? d.track.at(turn + e) : Point(c.lat + cos(way) * e / 111_195, c.lon + sin(way) * e / 111_195 / cos(c.lat * .pi / 180)); if h.update(.init(at: p, speed: 11, course: way * 180 / .pi, accuracy: 8, time: Double(s)), minute: 0).needsRoute { asked = e; break } }
    check(asked.map { $0 > 0 && $0 < 200 } ?? false, "asks for a new route after a missed turn", "\(String(describing: asked))")
    let hi = Guide(d, tongue: .hindi).update(.init(at: d.track.at(d.steps[0].at - 40), speed: 5, course: nil, accuracy: 5, time: 0), minute: 0).say; check(hi.count == 1 && hi[0].hasPrefix("गोल चक्कर"), "Hindi", "\(hi)")

    // Never the banned way: no route may enter an expressway unless asked.
    let slow = try? r.route(a, manali); var o = RideOptions(); o.expressways = true; let fast = try? r.route(a, manali, options: o)
    check(slow != nil && fast != nil && slow!.seconds > fast!.seconds, "expressways only when asked")
    check((try? r.route(Point(28.6139, 77.209), a)) != nil, "start inside a closed area")
    check(f.search("rohtang", near: nil).first?.kind == .pass && f.search("  khardung la", near: nil).first?.name == "Khardung La", "place search")
    check(f.nearest(.fuel, to: manali).first.map { $0.away! < 5000 } ?? false, "nearest fuel")
}
