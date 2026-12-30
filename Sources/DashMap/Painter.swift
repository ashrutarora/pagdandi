import CoreGraphics
import CoreText
import DashCore
import Foundation

/// Everything the picture depends on.
public struct Scene {
    public var at: Point, heading: Double, metresAcross: Double, night: Bool
    public var route: Track?, done: Double = 0
    public var speed: Int?, altitude: Int?, limit: Int?, note: String?
    public var arrow = true, turnCard = false, marks: [Point] = []
    public init(at: Point, heading: Double = 0, metresAcross: Double = 900, night: Bool = false) { self.at = at; self.heading = heading; self.metresAcross = metresAcross; self.night = night }
}

struct Theme {
    var land, green, ice, sand, built, water, river, building, roadEdge, path, small, medium, large, motorway, rail, route, routeDone, routeEdge, text, halo, chip, chipText: CGColor
    static func c(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
    // Strong contrast on purpose: this is read in a second, in sun or rain, through a tinted visor.
    static let day = Theme(land: c(0xEDEAE2), green: c(0xD3E2C4), ice: c(0xFFFFFF), sand: c(0xF3E6C4), built: c(0xE1DCD3), water: c(0x9CCBE8), river: c(0x7DB9DF), building: c(0xD3CCC0), roadEdge: c(0x8E8779), path: c(0xA08E70), small: c(0xFFFFFF), medium: c(0xFFFFFF), large: c(0xFFDE8A), motorway: c(0xFFC24D), rail: c(0x9A948A), route: c(0x0B57D0), routeDone: c(0x8FA3BF), routeEdge: c(0xFFFFFF), text: c(0x23201B), halo: c(0xFFFFFF), chip: c(0x1B1A18), chipText: c(0xFFFFFF))
    static let night = Theme(land: c(0x14171C), green: c(0x18241F), ice: c(0x2B3440), sand: c(0x262318), built: c(0x1D2127), water: c(0x0F3550), river: c(0x1C5478), building: c(0x272C34), roadEdge: c(0x080A0D), path: c(0x5E5A50), small: c(0x4A515C), medium: c(0x6C7582), large: c(0x9A8452), motorway: c(0xB98F3F), rail: c(0x4A4E55), route: c(0x4DA3FF), routeDone: c(0x33485F), routeEdge: c(0x061A30), text: c(0xF1EEE6), halo: c(0x0B0D10), chip: c(0xF1EEE6), chipText: c(0x14171C))
}

/// The round glass, in picture coordinates with y down. Measured from photos by the TripperDash++ project.
public enum Glass {
    public static let centre = CGPoint(x: 262, y: 263), radius: CGFloat = 264
    /// The dash draws its own turn card here, on top of the picture.
    public static let card = CGPoint(x: 79, y: 228), cardRadius: CGFloat = 68
    public static func shows(_ r: CGRect, turnCard: Bool) -> Bool {
        let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
        guard r.minX >= 2, r.minY >= 2, r.maxX <= 524, r.maxY <= 298, corners.allSatisfy({ hypot($0.x - centre.x, $0.y - centre.y) <= radius - 4 }) else { return false }
        guard turnCard else { return true }
        let near = CGPoint(x: min(max(card.x, r.minX), r.maxX), y: min(max(card.y, r.minY), r.maxY))
        return hypot(near.x - card.x, near.y - card.y) > cardRadius + 4
    }
}

public final class Painter {
    private let files: [MapFile], w: CGFloat, h: CGFloat, glass: Bool
    /// Where you are in the picture: low, so most of it shows the road ahead.
    public var rider: CGPoint
    private var cache: [TileID: Tile?] = [:], order: [TileID] = []

    /// The dash's picture.
    public convenience init(_ files: [MapFile]) { self.init(files, size: CGSize(width: Picture.width, height: Picture.height), rider: CGPoint(x: 270, y: 214), glass: true) }
    /// Any other size, such as the phone's own screen, without the round glass and the readouts.
    public init(_ files: [MapFile], size: CGSize, rider: CGPoint, glass: Bool = false) { self.files = files; w = size.width; h = size.height; self.rider = rider; self.glass = glass }

    /// Where a point on this picture is on the ground, and the other way round.
    public func ground(_ p: CGPoint, _ s: Scene) -> Point {
        let q = p.applying(view(s).0.inverted()), lat = atan(sinh(.pi * (1 - 2 * q.y))) * 180 / .pi
        return Point(lat, q.x * 360 - 180)
    }
    public func picture(_ p: Point, _ s: Scene) -> CGPoint { Self.world(p).applying(view(s).0) }

    private func view(_ s: Scene) -> (CGAffineTransform, Double) {
        let me = Self.world(s.at), size = Double(w) / s.metresAcross * 2 * .pi * 6_378_137 * cos(s.at.lat * .pi / 180) // pixels around the world
        return (CGAffineTransform(translationX: -me.x, y: -me.y).concatenating(CGAffineTransform(scaleX: size, y: size))
            .concatenating(CGAffineTransform(rotationAngle: -s.heading * .pi / 180)).concatenating(CGAffineTransform(translationX: rider.x, y: rider.y)), size)
    }

    static func world(_ p: Point) -> CGPoint {
        let s = sin(min(max(p.lat, -85), 85) * .pi / 180)
        return CGPoint(x: (p.lon + 180) / 360, y: 0.5 - log((1 + s) / (1 - s)) / (4 * .pi))
    }

    /// Draws into a context of 526 x 300 whose y axis points up, which is how iPhone picture buffers come.
    public func draw(_ s: Scene, in g: CGContext) {
        let t = s.night ? Theme.night : Theme.day, view: CGAffineTransform, size: Double
        (view, size) = self.view(s)
        g.saveGState(); defer { g.restoreGState() }
        g.translateBy(x: 0, y: h); g.scaleBy(x: 1, y: -1)
        g.setFillColor(t.land); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.setLineJoin(.round); g.setLineCap(.round)

        let ideal = Int((log2(size / 512) + 0.35).rounded(.down)), z = min(max(ideal, 0), files.map(\.maxZoom).max() ?? 14), n = Double(1 << z)
        let box = CGRect(x: 0, y: 0, width: w, height: h).applying(view.inverted())
        var tiles: [(Tile, CGAffineTransform)] = []
        for x in Int((box.minX * n).rounded(.down))...Int((box.maxX * n).rounded(.down)) {
            for y in Int((box.minY * n).rounded(.down))...Int((box.maxY * n).rounded(.down)) {
                guard y >= 0, y < 1 << z, let tile = tile(TileID(z, (x % (1 << z) + (1 << z)) % (1 << z), y)) else { continue }
                let m = CGAffineTransform(scaleX: 1 / n, y: 1 / n).concatenating(CGAffineTransform(translationX: Double(x) / n, y: Double(y) / n)).concatenating(view)
                if CGRect(x: 0, y: 0, width: 1, height: 1).applying(m).intersects(CGRect(x: 0, y: 0, width: w, height: h)) { tiles.append((tile, m)) }
            }
        }

        func fill(_ c: CGColor, _ p: (Tile) -> CGPath) { g.setFillColor(c); for (tile, m) in tiles { add(p(tile), m); g.fillPath() } }
        func line(_ c: CGColor, _ width: CGFloat, _ p: (Tile) -> CGPath) { g.setStrokeColor(c); g.setLineWidth(width); for (tile, m) in tiles { add(p(tile), m); g.strokePath() } }
        func add(_ p: CGPath, _ m: CGAffineTransform) { g.saveGState(); g.concatenate(m); g.addPath(p); g.restoreGState() }

        for (kind, c) in [(Tile.Ground.built, t.built), (.green, t.green), (.sand, t.sand), (.ice, t.ice)] { fill(c) { $0.ground[kind.rawValue] } }
        fill(t.water) { $0.water }
        let across = s.metresAcross * 526 / Double(w) // as if on the dash, so both look alike
        let k = CGFloat(min(1.5, max(0.24, pow(900 / (s.metresAcross * 526 / Double(w)), 0.45)))) // roads get wider as you zoom in
        line(t.river, 2.2 * k) { $0.rivers }
        if across < 1600 { fill(t.building) { $0.buildings } }
        line(t.rail, 1.6) { $0.rails }
        let widths: [CGFloat] = [1.8, 5, 8, 10.5, 12], colours = [t.path, t.small, t.medium, t.large, t.motorway]
        for r in Tile.Road.allCases {
            if across > [3000, 9000, 45_000, 700_000, .infinity][r.rawValue] { continue }
            if r == .path { g.setLineDash(phase: 0, lengths: [4, 4]) } else { line(t.roadEdge, widths[r.rawValue] * k + min(2, 2.6 * k)) { $0.roads[r.rawValue] } }
            line(colours[r.rawValue], widths[r.rawValue] * k) { $0.roads[r.rawValue] }
            g.setLineDash(phase: 0, lengths: [])
        }
        if let route = s.route { draw(route, s, view, t, g, max(7, 9 * k)) }
        for m in s.marks { pin(picture(m, s), g) }
        if s.arrow { arrow(g, t) }

        var taken = [CGRect(x: rider.x - 22, y: rider.y - 24, width: 44, height: 48)]
        if glass { chips(s, t, g, &taken) }; names(tiles, s, t, g, &taken)
    }

    private func tile(_ id: TileID) -> Tile? {
        if let hit = cache[id] { return hit }
        let made = files.lazy.compactMap { $0.tile(id) }.first.map(Tile.init)
        cache[id] = .some(made); order.append(id)
        if order.count > 80 { cache[order.removeFirst()] = nil }
        return made
    }

    private func draw(_ r: Track, _ s: Scene, _ view: CGAffineTransform, _ t: Theme, _ g: CGContext, _ width: CGFloat) {
        // Only the part near you: a long trip has far more points than the picture can show.
        let reach = s.metresAcross * 5
        func path(_ from: Double, _ to: Double) -> CGPath? {
            guard to > from else { return nil }
            let p = CGMutablePath(); p.move(to: Self.world(r.at(from)), transform: view)
            var i = r.index(after: from)
            while i < r.points.count, r.sums[i] < to { p.addLine(to: Self.world(r.points[i]), transform: view); i += 1 }
            p.addLine(to: Self.world(r.at(to)), transform: view); return p
        }
        func stroke(_ p: CGPath, _ c: CGColor, _ w: CGFloat) { g.addPath(p); g.setStrokeColor(c); g.setLineWidth(w); g.strokePath() }
        if let p = path(max(0, s.done - reach), s.done) { stroke(p, t.routeEdge, width + 4); stroke(p, t.routeDone, width) }
        if let p = path(s.done, min(r.length, s.done + reach)) { stroke(p, t.routeEdge, width + 4); stroke(p, t.route, width) }
    }

    private func arrow(_ g: CGContext, _ t: Theme) {
        let c = rider, p = CGMutablePath()
        p.addLines(between: [CGPoint(x: c.x, y: c.y - 19), CGPoint(x: c.x + 14, y: c.y + 14), CGPoint(x: c.x, y: c.y + 7), CGPoint(x: c.x - 14, y: c.y + 14)]); p.closeSubpath()
        g.addPath(p); g.setStrokeColor(Theme.c(0xFFFFFF)); g.setLineWidth(6); g.strokePath()
        g.addPath(p); g.setFillColor(Theme.c(0xD3341F)); g.fillPath()
    }

    private func pin(_ p: CGPoint, _ g: CGContext) {
        let q = CGMutablePath(); q.addArc(center: CGPoint(x: p.x, y: p.y - 18), radius: 10, startAngle: .pi * 0.85, endAngle: .pi * 0.15, clockwise: false); q.addLine(to: p); q.closeSubpath()
        g.addPath(q); g.setStrokeColor(Theme.c(0xFFFFFF)); g.setLineWidth(5); g.strokePath(); g.addPath(q); g.setFillColor(Theme.c(0xD3341F)); g.fillPath()
        g.setFillColor(Theme.c(0xFFFFFF)); g.fillEllipse(in: CGRect(x: p.x - 3.5, y: p.y - 21.5, width: 7, height: 7))
    }

    // MARK: Words

    private func text(_ s: String, _ size: CGFloat, _ c: CGColor, bold: Bool = true) -> (CTLine, CGRect) { Ink.text(s, size, c, bold: bold) }
    private func put(_ l: CTLine, _ at: CGPoint, _ g: CGContext) { Ink.put(l, at, g) }

    private func chips(_ s: Scene, _ t: Theme, _ g: CGContext, _ taken: inout [CGRect]) {
        func chip(_ big: String, _ small: String, _ right: CGFloat, _ bottom: CGFloat) {
            let a = text(big, 24, t.chipText), b = text(small, 14, t.chipText), w = a.1.width + b.1.width + 22
            let r = CGRect(x: right - w, y: bottom - 34, width: w, height: 34)
            g.addPath(CGPath(roundedRect: r, cornerWidth: 9, cornerHeight: 9, transform: nil)); g.setFillColor(t.chip); g.fillPath()
            put(a.0, CGPoint(x: r.minX + 9, y: r.maxY - 9), g); put(b.0, CGPoint(x: r.minX + 13 + a.1.width, y: r.maxY - 9), g); taken.append(r.insetBy(dx: -4, dy: -4))
        }
        if let a = s.altitude { chip("\(a)", "m", 512, 290) }
        if let v = s.speed { chip("\(v)", "km/h", 512, 250) }
        if let l = s.limit {
            let r = CGRect(x: 462, y: 158, width: 46, height: 46); taken.append(r)
            g.setFillColor(Theme.c(0xFFFFFF)); g.fillEllipse(in: r); g.setStrokeColor(Theme.c(0xD3341F)); g.setLineWidth(6); g.strokeEllipse(in: r.insetBy(dx: 3, dy: 3))
            let n = text("\(l)", l > 99 ? 16 : 20, Theme.c(0x1B1A18)); put(n.0, CGPoint(x: r.midX - n.1.width / 2, y: r.midY + 7), g)
        }
        if let note = s.note {
            let n = text(note, 17, Theme.c(0x1B1A18)), w = min(n.1.width + 24, 250), r = CGRect(x: 262 - w / 2, y: 26, width: w, height: 30)
            g.addPath(CGPath(roundedRect: r, cornerWidth: 9, cornerHeight: 9, transform: nil)); g.setFillColor(Theme.c(0xFFC24D)); g.fillPath()
            put(n.0, CGPoint(x: 262 - n.1.width / 2, y: r.maxY - 9), g); taken.append(r.insetBy(dx: -4, dy: -4))
        }
    }

    private func names(_ tiles: [(Tile, CGAffineTransform)], _ s: Scene, _ t: Theme, _ g: CGContext, _ taken: inout [CGRect]) {
        let all = tiles.flatMap { tile, m in tile.names.map { ($0, $0.at.applying(m)) } }.sorted { ($0.0.rank, $0.0.text) < ($1.0.rank, $1.0.text) }
        var refs: Set<String> = [], count = 0
        for (n, p) in all where count < (glass ? 9 : 26) {
            if n.kind == .ref, !refs.insert(n.text).inserted { continue }
            let l = text(n.text, n.kind == .ref ? 13 : n.kind == .place ? 17 : 15, n.kind == .ref ? t.chipText : t.text)
            guard l.1.width < 190 else { continue }
            let icon: CGFloat = n.kind == .fuel || n.kind == .pass || n.kind == .peak ? 20 : 0
            let r = CGRect(x: p.x - (l.1.width + icon) / 2 - 4, y: p.y - 10, width: l.1.width + icon + 8, height: 20)
            guard glass ? Glass.shows(r, turnCard: s.turnCard) : CGRect(x: 4, y: 58, width: w - 8, height: h - 62).contains(r), !taken.contains(where: { $0.intersects(r) }) else { if n.kind == .ref { refs.remove(n.text) }; continue }
            taken.append(r.insetBy(dx: -3, dy: -2)); count += 1
            if n.kind == .ref { g.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil)); g.setFillColor(t.chip); g.fillPath() }
            if n.kind == .fuel { g.setFillColor(Theme.c(0x1E7A46)); g.fillEllipse(in: CGRect(x: r.minX + 2, y: r.midY - 8, width: 16, height: 16)); let f = text("F", 11, Theme.c(0xFFFFFF)); put(f.0, CGPoint(x: r.minX + 10 - f.1.width / 2, y: r.midY + 4), g) }
            if n.kind == .pass || n.kind == .peak {
                g.setFillColor(Theme.c(n.kind == .pass ? 0xD3341F : 0x7A7266)); g.addLines(between: [CGPoint(x: r.minX + 2, y: r.midY + 6), CGPoint(x: r.minX + 9, y: r.midY - 7), CGPoint(x: r.minX + 16, y: r.midY + 6)]); g.fillPath()
            }
            let at = CGPoint(x: r.minX + 4 + icon, y: r.midY + (n.kind == .ref ? 5 : 6))
            if n.kind != .ref { g.saveGState(); g.setTextDrawingMode(.stroke); g.setLineWidth(4); g.setStrokeColor(t.halo); let halo = text(n.text, n.kind == .place ? 17 : 15, t.halo); halo.0.stroke(at, g, t.halo); g.restoreGState() }
            put(l.0, at, g)
        }
    }
}

private extension CTLine {
    /// Draws the outline behind a name so it stays readable over roads.
    func stroke(_ at: CGPoint, _ g: CGContext, _ c: CGColor) {
        for run in CTLineGetGlyphRuns(self) as! [CTRun] {
            let n = CTRunGetGlyphCount(run), font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: n), spots = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(), &glyphs); CTRunGetPositions(run, CFRange(), &spots)
            for i in 0..<n {
                var m = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: at.x + spots[i].x, ty: at.y - spots[i].y)
                if let p = CTFontCreatePathForGlyph(font, glyphs[i], &m) { g.addPath(p) }
            }
        }
        g.setStrokeColor(c); g.strokePath()
    }
}
