import DashCore
import Foundation

/// Compared with bytes recorded in better-dash and Open Dash. The counter byte is set to zero in both.
func wire() {
    let o = Recorded.opening("x", WallClock(hour: 14, minute: 51, second: 52))
    same(o[0], "0016000200000000020100054b314720000804000101", "ask for key")
    same(o[2], "0018000200000000020100054b31472000060600030e3334", "time")
    same(o[3], "0016000200000000020100054b314720000557000155", "opening 3")
    same(o[4], "0016000200000000020100054b3147200005560001aa", "opening 4")
    same(o[5], "0016000200000000020100054b3147200006050001aa", "opening 5")
    same(o[6], "0016000200000000020100054b3147200005170001aa", "opening 6")
    same(o[7], "001d000200000000020100054b314720000a020008aa55000000000000", "opening 7")
    same(o[8], "0044000a00000000020100054b3147200006080001ff060300015506040001a2060f0001aa0601000101054c000113052d00020000051b0001190521000132054d000132", "opening 8")
    same(Recorded.alive, "0049000b00000000020100054b3147200006080001010610000141060300015506040001a2060f0001aa0601000101054c000113052d00020000051b0001190521000132054d000132", "alive")
    same(Recorded.context, "0016000200000000020100054B31472000052E00011E", "context")
    same(Recorded.noFavourites, "002A000600000000020100054B31472000052F0001000530000100053100010005320001000533000100", "no favourites")
    same(Recorded.start, "0016000200000000020100054B31472000068000010B", "start")
    same(Recorded.gotKeyFrame, "0016000200000000020100054B314720000611000155", "key frame answer")

    let c = Card(title: "Taille de Mas du Gr", turn: 0x3C, toTurn: 10, toEnd: 7900, arriveAt: 183)
    same(Recorded.route(c, showing: false), "007e001100000000020100054b31472000050100145461696c6c65206465204d617320647520477200050200013c0503000134050500020000050600013005070001300508000430333033055400013005090002004f0546000110050a000155050c000104050b0006303031303030055500012006050001aa060d0001aa", "route card")

    check(Turn.roundabout(exit: 1) == 0x0B && Turn.roundabout(exit: 9) == 0x13 && Turn.roundabout(exit: 10) == 0x46 && Turn.roundabout(exit: nil) == 0x0A && Turn.roundabout(exit: 10, leftHand: false) == 0x50, "roundabout codes")
    check(String(decoding: utf8("मनाली से लेह", max: 11), as: UTF8.self) == "मना", "Hindi names keep whole letters")
    for n in 0..<40 { _ = Packet.parse(Bytes(repeating: 255, count: n)) }
    check(Packet.parse([0, 12, 0, 1, 0, 0, 0, 0, 7, 0, 0, 99]).isEmpty, "damaged message")
}

func lines() {
    // Bengaluru, 21 June 2026: sunrise 05:54, sunset 18:48 Indian time.
    let blr = Point(12.97, 77.59), day = 1_781_980_200.0 // midnight in India
    func at(_ h: Double, _ m: Double) -> Double { Sun.height(blr, day + h * 3600 + m * 60) }
    check(abs(at(5, 54) + 0.8) < 1 && abs(at(18, 48) + 0.8) < 1 && at(12, 21) > 78 && at(0, 0) < -50, "sun", "\(at(5, 54)) \(at(18, 48)) \(at(12, 21))")
    check(abs(metres(Point(32, 77), Point(32.01, 77)) - 1112) < 1 && abs(bearing(Point(32, 77), Point(32, 77.01)) - 90) < 0.1, "distance and direction")
    let t = Track([Point(32, 77), Point(32.01, 77), Point(32.01, 77.01)])!, f = t.find(Point(32.005, 77.0003))
    check(abs(f.done - 556) < 1 && abs(f.off - 28.3) < 0.5 && metres(t.at(f.done), f.at) < 0.01, "place on a line")
    // Out and back on the same road: the nearest point alone cannot tell which half you are on.
    let up = (0...100).map { Point(32 + Double($0) * 0.0002, 77) }, back = (0..<100).reversed().map { Point(32 + Double($0) * 0.0002, 77.00002) }
    let loop = Track(up + back)!; var last = 0.0, worst = 0.0
    for i in 0...200 { let p = i <= 100 ? i : 200 - i; last = loop.find(Point(32 + Double(p) * 0.0002, 77.00001), last: last).done; worst = max(worst, abs(last - Double(i) * 22.24)) }
    check(worst < 30, "out and back", "\(worst) m")
    let g = GPX.read(Data(#"<?xml version="1.0"?><gpx><metadata><name>Rohtang &amp; back</name></metadata><!-- <trkseg> --><wpt lat="1" lon="1"><name>no</name></wpt><trk><trkseg><trkpt lon="77.1" lat="32.1"><ele>9</ele></trkpt><trkpt lat='32.2' lon='77.2'/><trkpt lat="999" lon="1"/></trkseg><trkseg/></trk></gpx>"#.utf8))
    check(g.name == "Rohtang & back" && g.tracks.count == 1 && g.tracks[0].points == [Point(32.1, 77.1), Point(32.2, 77.2)], "GPX")
    check(GPX.read(Data("nonsense".utf8)).tracks.isEmpty, "not a GPX")
}
