// preview <map.pmtiles> <out.png> <lat> <lon> <heading> <metres across> [night] [track.gpx]
import CoreGraphics
import DashCore
import DashMap
import Foundation
import ImageIO

let a = CommandLine.arguments
guard a.count >= 7, let file = MapFile(URL(fileURLWithPath: a[1])), let lat = Double(a[3]), let lon = Double(a[4]), let head = Double(a[5]), let across = Double(a[6]) else { print("preview <map> <out.png> <lat> <lon> <heading> <metres across> [night] [track.gpx]"); exit(2) }
var s = Scene(at: Point(lat, lon), heading: head, metresAcross: across, night: a.contains("night"))
s.speed = 42; s.altitude = 3120
if let g = a.first(where: { $0.hasSuffix(".gpx") }), let d = FileManager.default.contents(atPath: g), let t = GPX.read(d).tracks.first {
    let p = t.find(s.at); s.route = t; s.done = p.done; s.at = p.at; s.heading = bearing(p.at, t.at(p.done + 25))
}
let g = CGContext(data: nil, width: Picture.width, height: Picture.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
if a.contains("card") { s.turnCard = true }
let pages: [String: Page] = ["trip": .figures(title: "Trip", big: "64", unit: "km/h", rows: [.init("left", "182 km"), .init("arrive", "16:40"), .init("height", "3978 m")]),
    "fuel": .list(title: "Fuel nearby", rows: [.init("Indian Oil Tandi", "12 km"), .init("HP Petrol Pump Keylong", "19 km"), .init("Fuel", "38 km"), .init("Bharat Petroleum Manali", "71 km")], chosen: 0),
    "weather": .figures(title: "Weather in Keylong", big: "4°", unit: "Snow", rows: [.init("rain, 3 h", "70%"), .init("wind", "28 km/h"), .init("sunset", "17:31")]),
    "message": .message(title: "No route yet", text: "Pick a place on your phone, or press for fuel nearby")]
let painter = Painter([file]); var times: [Double] = []
for _ in 0..<20 { let t = Date(); if let p = a.compactMap({ pages[$0] }).first { p.draw(night: s.night, turnCard: s.turnCard, in: g) } else { painter.draw(s, in: g) }; times.append(Date().timeIntervalSince(t) * 1000) }
print(String(format: "first picture %.1f ms, then %.1f ms", times[0], times.dropFirst().reduce(0, +) / 19))
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(out, g.makeImage()!, nil); CGImageDestinationFinalize(out)
