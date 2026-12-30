// route <file.roads> <lat,lon> <lat,lon> [expressways] [paved] [quiet] [out.gpx]      or      route <file.roads> find <words> [lat,lon]
import DashCore
import Foundation
import Roads

let a = CommandLine.arguments
func point(_ s: String) -> Point? { let p = s.split(separator: ",").compactMap { Double($0) }; return p.count == 2 ? Point(p[0], p[1]) : nil }
guard a.count > 3, let f = RoadFile(URL(fileURLWithPath: a[1])) else { print("route <file.roads> <lat,lon> <lat,lon> [expressways] [paved] [quiet]\nroute <file.roads> find <words> [lat,lon]"); exit(2) }
if a[2] == "find" {
    let t = Date(), r = f.search(a[3], near: a.count > 4 ? point(a[4]) : nil, limit: 8)
    print(String(format: "%.0f ms", Date().timeIntervalSince(t) * 1000)); for p in r { print(" ", p.kind, "|", p.name, "|", p.detail, "|", p.at.lat, p.at.lon, "|", p.away.map { "\(Int($0 / 1000)) km" } ?? "") }
    exit(0)
}
var o = RideOptions(); o.expressways = a.contains("expressways"); o.avoidUnpaved = a.contains("paved"); o.quietRoads = a.contains("quiet")
let r = Router(f), t = Date()
do {
    let w = try r.route(point(a[2])!, point(a[3])!, options: o)
    print(String(format: "%.1f km, %.1f h, %.1f km unpaved, %d steps. Took %.0f ms, looked at %d stretches", w.metres / 1000, w.seconds / 3600, w.unpaved / 1000, w.steps.count, Date().timeIntervalSince(t) * 1000, r.looked))
    for s in w.steps.prefix(a.contains("all") ? 999 : 14) { print(String(format: "  %8.2f km  %02x  ", s.at / 1000, s.turn), Turn(rawValue: s.turn).map { "\($0)" } ?? "roundabout exit \(s.exit ?? 0)", "|", s.name, "|", s.ref) }
    if let g = a.first(where: { $0.hasSuffix(".gpx") }) { try ("<gpx><trk><trkseg>" + w.track.points.map { "<trkpt lat=\"\($0.lat)\" lon=\"\($0.lon)\"/>" }.joined() + "</trkseg></trk></gpx>").write(toFile: g, atomically: true, encoding: .utf8) }
} catch { print("no route:", error) }
