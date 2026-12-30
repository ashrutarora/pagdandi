import DashCore
import DashMap
import SwiftUI

/// The phone's own map: the same painter as the dash, dragged and pinched. Pictures are made off the main thread.
struct MapCanvas: View {
    @ObservedObject var ride: Ride
    @Binding var centre: Point?
    @Binding var across: Double
    var marks: [Point], route: Track?, done: Double, night: Bool
    var onHold: (Point) -> Void

    @StateObject private var maker = Maker()
    @Keep private var drag = CGSize.zero
    @Keep private var pinch = 1.0
    @Environment(\.displayScale) private var sharp

    var body: some View {
        GeometryReader { g in
            let at = centre ?? ride.here?.at ?? Point(20.6, 78.9)
            let want = Maker.Job(at: at, across: across, size: g.size, scale: min(sharp, 2), night: night, done: done, length: route?.length ?? 0, marks: marks, me: ride.here?.at, facing: ride.here?.course, files: ride.library.maps.count)
            ZStack {
                (night ? Color(red: 0.08, green: 0.09, blue: 0.11) : Color(red: 0.93, green: 0.92, blue: 0.89))
                if let i = maker.image, let j = maker.shown {
                    // Until the new picture is ready, the old one is moved and stretched to where it belongs.
                    let p = Maker.shift(from: j, to: at, across: across)
                    Image(decorative: i, scale: j.scale).scaleEffect(j.across / across * pinch).offset(x: (p.width * pinch) + drag.width, y: (p.height * pinch) + drag.height)
                    if let me = ride.here?.at { let q = Maker.shift(from: want, to: me, across: across); Dot(facing: ride.here?.course).offset(x: -q.width * pinch + drag.width, y: -q.height * pinch + drag.height) }
                }
            }
            .frame(width: g.size.width, height: g.size.height).clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4).onChanged { drag = $0.translation }.onEnded { v in centre = Maker.move(at, by: v.translation, across: across, width: g.size.width); drag = .zero }
                .simultaneously(with: MagnifyGesture().onChanged { pinch = $0.magnification }.onEnded { v in across = min(4_000_000, max(150, across / v.magnification)); pinch = 1 }))
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).sequenced(before: DragGesture(minimumDistance: 0)).onEnded { v in
                if case .second(true, let d?) = v, hypot(d.translation.width, d.translation.height) < 10 { onHold(Maker.move(at, by: CGSize(width: g.size.width / 2 - d.startLocation.x, height: g.size.height / 2 - d.startLocation.y), across: across, width: g.size.width)) }
            })
            .onAppear { maker.ask(want, ride.library.maps, route) }
            .onChange(of: want) { _, w in maker.ask(w, ride.library.maps, route) }
        }
        .accessibilityElement().accessibilityLabel("Map").accessibilityHint("Drag to move, pinch to zoom, hold to pick a place")
        .accessibilityAdjustableAction { across = min(4_000_000, max(150, $0 == .increment ? across / 2 : across * 2)) }
    }

    private struct Dot: View {
        var facing: Double?
        var body: some View {
            ZStack {
                Circle().fill(.white).frame(width: 24, height: 24).shadow(radius: 2)
                if let f = facing { Image(systemName: "location.north.fill").font(.system(size: 15)).foregroundStyle(Look.red).rotationEffect(.degrees(f)) } else { Circle().fill(Look.red).frame(width: 15, height: 15) }
            }.accessibilityHidden(true)
        }
    }
}

final class Maker: ObservableObject {
    struct Job: Equatable { var at: Point, across: Double, size: CGSize, scale: CGFloat, night: Bool, done: Double, length: Double, marks: [Point], me: Point?, facing: Double?, files: Int
        static func == (a: Job, b: Job) -> Bool { a.at == b.at && a.across == b.across && a.size == b.size && a.night == b.night && a.length == b.length && a.marks == b.marks && a.files == b.files && abs(a.done - b.done) < 40 } }
    @Published private(set) var image: CGImage?
    private(set) var shown: Job?
    private let queue = DispatchQueue(label: "phone map", qos: .userInteractive)
    private var painter: Painter?, made: Job?, waiting: (Job, [MapFile], Track?)?, busy = false

    static func metresPerPoint(_ across: Double, _ width: CGFloat) -> Double { across / Double(max(1, width)) }
    static func shift(from j: Job, to p: Point, across: Double) -> CGSize {
        func y(_ l: Double) -> Double { log(tan(.pi / 4 + l * .pi / 360)) * 6_378_137 }
        let k = cos(j.at.lat * .pi / 180) / metresPerPoint(across, j.size.width)
        return CGSize(width: (j.at.lon - p.lon) * .pi / 180 * 6_378_137 * k, height: (y(p.lat) - y(j.at.lat)) * k)
    }
    static func move(_ p: Point, by d: CGSize, across: Double, width: CGFloat) -> Point {
        let m = metresPerPoint(across, width); return Point(min(84, max(-84, p.lat + Double(d.height) * m / 111_320)), p.lon - Double(d.width) * m / 111_320 / cos(p.lat * .pi / 180))
    }

    func ask(_ j: Job, _ files: [MapFile], _ route: Track?) {
        if busy { waiting = (j, files, route); return }
        guard j.size.width > 10, j.size.height > 10 else { return }
        busy = true
        queue.async {
            if self.painter == nil || self.made?.size != j.size || self.made?.files != j.files { self.painter = Painter(files, size: j.size, rider: CGPoint(x: j.size.width / 2, y: j.size.height / 2)) }
            self.made = j; let w = Int(j.size.width * j.scale), h = Int(j.size.height * j.scale); var i: CGImage?
            if let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                g.scaleBy(x: j.scale, y: j.scale); var s = Scene(at: j.at, metresAcross: j.across, night: j.night); s.arrow = false; s.route = route; s.done = j.done; s.marks = j.marks
                self.painter!.draw(s, in: g); i = g.makeImage()
            }
            DispatchQueue.main.async { self.shown = j; self.image = i; self.busy = false; if let (a, b, c) = self.waiting { self.waiting = nil; self.ask(a, b, c) } }
        }
    }
}
