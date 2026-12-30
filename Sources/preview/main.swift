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
let painter = Painter([file]); var times: [Double] = []
for _ in 0..<20 { let t = Date(); painter.draw(s, in: g); times.append(Date().timeIntervalSince(t) * 1000) }
print(String(format: "first picture %.1f ms, then %.1f ms", times[0], times.dropFirst().reduce(0, +) / 19))
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(out, g.makeImage()!, nil); CGImageDestinationFinalize(out)
