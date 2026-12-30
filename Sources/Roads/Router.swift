import DashCore
import Foundation

public struct RideOptions: Sendable, Equatable {
    /// Two-wheelers are banned on most Indian expressways, so they are off unless asked for.
    public var expressways = false, avoidUnpaved = false, quietRoads = false, avoidFerries = false
    public init() {}
}

public struct Step: Sendable, Equatable {
    /// Metres from the start of the route.
    public var at: Double, turn: UInt8, name: String, ref: String, exit: Int?
}

public struct Route: Sendable {
    public var track: Track, steps: [Step], seconds: Double
    /// Where each stretch starts, how long riding it takes, and its signposted limit (0 when unknown).
    public var stretches: [(at: Double, seconds: Double, limit: Int)]
    public var unpaved: Double
    /// Where each stop is, the last one being the end.
    public var stops: [Double]
    /// True for a line someone else drew, such as a GPX file: we follow it and never replace it.
    public var fixed = false
    public var metres: Double { track.length }

    public init(track: Track, steps: [Step], seconds: Double, stretches: [(at: Double, seconds: Double, limit: Int)], unpaved: Double) {
        self.track = track; self.steps = steps; self.seconds = seconds; self.stretches = stretches; self.unpaved = unpaved; stops = [track.length]
    }

    /// Follows a line as it is, guessing a steady 40 km/h.
    public init(following t: Track) {
        self.init(track: t, steps: [Step(at: t.length, turn: Turn.arrive.rawValue, name: "", ref: "", exit: nil)], seconds: t.length / 11, stretches: [(0, t.length / 11, 0)], unpaved: 0); fixed = true
    }

    /// Joins the next leg on. The first leg's arrival stays as a step, so a stop is announced.
    mutating func add(_ r: Route) {
        let at = metres; guard let t = Track(track.points + r.track.points) else { return }
        let off = t.length - r.metres; track = t
        steps += r.steps.map { var s = $0; s.at += off; return s }; stretches += r.stretches.map { ($0.at + off, $0.seconds, $0.limit) }
        seconds += r.seconds; unpaved += r.unpaved; stops = stops.dropLast() + [at] + r.stops.map { $0 + off }
    }

    /// Riding time left from a distance along the route.
    public func secondsLeft(from d: Double) -> Double {
        var left = 0.0
        for (i, s) in stretches.enumerated() {
            let end = i + 1 < stretches.count ? stretches[i + 1].at : track.length
            if end <= d { continue }
            left += s.at >= d ? s.seconds : s.seconds * (end - d) / max(1, end - s.at)
        }
        return left
    }
    public func limit(at d: Double) -> Int { stretches.last { $0.at <= d }?.limit ?? 0 }
}

/// Finds a route on the phone. Works on stretches and not on junctions, so banned turns are respected.
public final class Router {
    public enum Failure: Error { case startFarFromRoad, endFarFromRoad, noWay }
    let f: RoadFile
    public private(set) var looked = 0
    private let live: Conditions
    public init(_ file: RoadFile, live: Conditions = Conditions()) { f = file; self.live = live }

    private struct Item { var key: Float, edge: Int32 }
    private struct Heap {
        var a: [Item] = []
        mutating func push(_ x: Item) { a.append(x); var i = a.count - 1; while i > 0 { let p = (i - 1) / 4; if a[p].key <= x.key { break }; a[i] = a[p]; i = p }; a[i] = x }
        mutating func pop() -> Item? {
            guard let top = a.first else { return nil }
            let x = a.removeLast(); if a.isEmpty { return top }
            var i = 0
            while true { let c = 4 * i + 1; if c >= a.count { break }; var m = c; for k in c..<min(c + 4, a.count) where a[k].key < a[m].key { m = k }; if a[m].key >= x.key { break }; a[i] = a[m]; i = m }
            a[i] = x; return top
        }
    }

    public func route(_ from: Point, through stops: [Point], heading: Double? = nil, options: RideOptions = RideOptions()) throws -> Route {
        var all: Route?, at = from
        for s in stops { let leg = try route(at, s, heading: all == nil ? heading : nil, options: options); if all == nil { all = leg } else { all!.add(leg) }; at = s }
        guard let all else { throw Failure.noWay }; return all
    }

    /// `heading` is where the bike points now, so a new route does not begin with a needless U-turn.
    public func route(_ a: Point, _ b: Point, heading: Double? = nil, options o: RideOptions = RideOptions()) throws -> Route {
        func ok(_ i: RoadInfo) -> Bool { (o.expressways || !i.has(RoadInfo.expressway)) && !(o.avoidFerries && i.kind == .ferry) }
        // A pin inside a park, an army area or a walled campus can sit next to roads that lead nowhere, so those
        // roads are skipped at first, and only used when nothing else works.
        func close(_ p: Point, _ wide: Bool) -> [(edge: Int, off: Double, along: Double)] {
            for r in wide ? [500.0, 3000] : [60, 400, 3000] { let n = f.near(p, within: r, limit: wide ? 200 : 8) { ok($0) && (wide || !$0.has(RoadInfo.island)) }; if !n.isEmpty { return n } }; return []
        }
        for wide in [false, true] {
            let from = close(a, wide), goal = close(b, wide)
            if !wide, from.isEmpty || goal.isEmpty { continue }
            if from.isEmpty { throw Failure.startFarFromRoad }; if goal.isEmpty { throw Failure.endFarFromRoad }
            // First look at main roads only once well away from both ends. If that finds nothing, look at everything.
            for prune in metres(a, b) > 30_000 ? [true, false] : [false] { if let r = find(a, b, from, goal, heading, o, prune, ok) { return r } }
        }
        throw Failure.noWay
    }

    private func find(_ a: Point, _ b: Point, _ from: [(edge: Int, off: Double, along: Double)], _ goal: [(edge: Int, off: Double, along: Double)], _ heading: Double?, _ o: RideOptions, _ prune: Bool, _ ok: (RoadInfo) -> Bool) -> Route? {
        let n = f.edgeCount
        let cost = calloc(n + 512, 4)!.assumingMemoryBound(to: Float.self), parent = calloc(n + 512, 4)!.assumingMemoryBound(to: Int32.self)
        defer { free(cost); free(parent) } // calloc, so pages never touched cost no memory
        var heap = Heap(), ends: [Int: [(k: Int, part: Double, extra: Double)]] = [:], partOf: [Int: Double] = [:], startPart: [Int: Double] = [:]
        looked = 0

        func seconds(_ e: Int) -> Double {
            let i = f.facts(e); var s = f.metresOf(e) / i.speed
            if o.avoidUnpaved, i.has(RoadInfo.unpaved) { s *= 4 }
            if o.quietRoads { s *= [2.2, 1.9, 1.5, 1.05, 1, 1, 1.15, 1.3, 1.3, 1][Int(i.kind.rawValue)] }
            if i.has(RoadInfo.lastResort) { s = s * 3 + 30 }
            if let d = live.delay[e] { s += d }
            return s
        }
        let ky = 111_195.0, kx = ky * cos(b.lat * .pi / 180), kxLow = min(kx, ky * cos(max(abs(a.lat), abs(b.lat)) * .pi / 180)) * 0.97
        func guess(_ node: Int) -> Double { let dy = (Double(f.nodes[2 * node]) / 1e6 - b.lat) * ky, dx = (Double(f.nodes[2 * node + 1]) / 1e6 - b.lon) * kxLow; return (dx * dx + dy * dy).squareRoot() / (o.expressways ? 25 : 18.5) }
        func far(_ node: Int, _ p: Point) -> Double { max(abs(Double(f.nodes[2 * node]) / 1e6 - p.lat) * ky, abs(Double(f.nodes[2 * node + 1]) / 1e6 - p.lon) * kx) }
        func relax(_ e: Int, _ c: Double, _ p: Int, _ h: Double) { let v = Float(c + 1); if cost[e] == 0 || v < cost[e] { cost[e] = v; parent[e] = Int32(p + 1); heap.push(Item(key: v + Float(h), edge: Int32(e))) } }

        var k = 0
        for g in goal { for (e, part) in [(g.edge, g.along), (f.reverse(g.edge) ?? -1, 1 - g.along)] where e >= 0 && k < 500 { ends[e, default: []].append((k, part, g.off)); partOf[k] = part; k += 1 } }
        for s in from {
            for (e, part) in [(s.edge, s.along), (f.reverse(s.edge) ?? -1, 1 - s.along)] where e >= 0 {
                var c = s.off
                if let h = heading { let p = f.points(e); if let t = Track(p) { let d = t.length * part, way = bearing(t.at(max(0, d - 5)), t.at(min(t.length, d + 5))); let turn = abs((way - h + 540).truncatingRemainder(dividingBy: 360) - 180); if turn > 100 { c += 90 } } }
                startPart[e] = part
                for g in ends[e] ?? [] where g.part >= part { relax(n + g.k, c + seconds(e) * (g.part - part) + g.extra, e, 0) }
                relax(e, c + seconds(e) * (1 - part), -1, guess(Int(f.to[e])))
            }
        }
        var found: Int?
        while let top = heap.pop() {
            let e = Int(top.edge)
            if e >= n { found = e; break }
            let node = Int(f.to[e]), sofar = Double(cost[e]) - 1
            if Double(top.key) > Double(cost[e]) + guess(node) + 0.5 { continue } // an older, worse entry
            looked += 1
            let outs = f.out(node), inWay = f.heading(e, end: true), junction = outs.count > 2, here = f.facts(e)
            let keep: UInt32 = prune ? { let d = min(far(node, a), far(node, b)); return d > 60_000 ? 3 : d > 15_000 ? 4 : 15 }() : 15
            for x in outs {
                let i = f.facts(x)
                if i.kind.rawValue > keep && i.kind != .ferry && i.kind.rawValue > here.kind.rawValue || !ok(i) || f.banned(e, x) || live.closed.contains(x) { continue }
                var c = sofar
                if f.sameStretch(e, x) { if outs.count > 1 { continue }; c += 30 }
                else if junction {
                    let t = (f.heading(x, end: false) - inWay + 540).truncatingRemainder(dividingBy: 360) - 180, s = abs(t)
                    c += s < 30 ? 0 : s < 130 ? (t > 0 ? 6 : 3) : 12
                }
                for g in ends[x] ?? [] { relax(n + g.k, c + seconds(x) * g.part + g.extra, e, 0); if cost[n + g.k] == Float(c + seconds(x) * g.part + g.extra + 1) { endEdge[g.k] = x } }
                relax(x, c + seconds(x), e, guess(Int(f.to[x])))
            }
        }
        guard let found else { return nil }
        var chain: [Int] = [], p = Int(parent[found]) - 1; let last = endEdge[found - n]; endEdge = [:]
        while p >= 0 { chain.append(p); p = Int(parent[p]) - 1 }
        chain.reverse()
        let endPart = partOf[found - n]!
        if let last { chain.append(last) }
        return build(chain, startPart[chain[0]]!, endPart)
    }
    private var endEdge: [Int: Int] = [:]

    private func build(_ chain: [Int], _ startPart: Double, _ endPart: Double) -> Route? {
        var all: [Point] = [], at = 0.0, stretches: [(at: Double, seconds: Double, limit: Int)] = [], starts: [Double] = [], unpaved = 0.0, total = 0.0
        for (i, e) in chain.enumerated() {
            guard let t = Track(f.points(e)) else { starts.append(at); continue }
            let a = i == 0 ? startPart * t.length : 0, b = i == chain.count - 1 ? endPart * t.length : t.length
            var part = [t.at(a)]; for (j, p) in t.points.enumerated() where t.sums[j] > a && t.sums[j] < b { part.append(p) }; part.append(t.at(max(a, b)))
            all += part; let info = f.facts(e), s = (b - a) / info.speed + (live.delay[e] ?? 0) * (b - a) / t.length
            starts.append(at); stretches.append((at, s, info.limit)); total += s; if info.has(RoadInfo.unpaved) { unpaved += b - a }; at += b - a
        }
        guard let track = Track(all) else { return nil }
        let scale = at > 0 ? track.length / at : 1
        let fix = stretches.map { (at: $0.at * scale, seconds: $0.seconds, limit: $0.limit) }
        return Route(track: track, steps: Directions(f, chain, starts.map { $0 * scale }, track.length).steps(), seconds: total, stretches: fix, unpaved: unpaved)
    }
}
