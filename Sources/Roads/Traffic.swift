import DashCore
import Foundation

/// Something on the road right now, in the direction of its line.
public struct Incident: Sendable, Equatable {
    public var id: String, line: [Point], closed: Bool, delay: Double, words: String
    public init(id: String, line: [Point], closed: Bool, delay: Double, words: String) { self.id = id; self.line = line; self.closed = closed; self.delay = delay; self.words = words }

    /// Reads TomTom's incident list. Only closures and real delays are kept.
    public static func read(_ d: Data) -> [Incident]? {
        struct Reply: Decodable {
            struct Item: Decodable {
                struct Shape: Decodable { var line: [[Double]]
                    enum K: String, CodingKey { case type, coordinates }
                    init(from d: Decoder) throws { let c = try d.container(keyedBy: K.self); line = try c.decode(String.self, forKey: .type) == "Point" ? [c.decode([Double].self, forKey: .coordinates)] : c.decode([[Double]].self, forKey: .coordinates) } }
                struct Facts: Decodable { struct Event: Decodable { var description: String? }; var id: String?, iconCategory: Int?, delay: Double?, events: [Event]? }
                var geometry: Shape, properties: Facts
            }
            var incidents: [Item]
        }
        guard let r = try? JSONDecoder().decode(Reply.self, from: d) else { return nil }
        return r.incidents.compactMap { i in
            let l = i.geometry.line.filter { $0.count >= 2 }.map { Point($0[1], $0[0]) }, p = i.properties, closed = p.iconCategory == 8, delay = p.delay ?? 0
            guard l.count > 1, closed || delay >= 60 else { return nil }
            return Incident(id: p.id ?? "\(l[0])\(l.last!)", line: l, closed: closed, delay: closed ? 0 : delay, words: p.events?.first?.description ?? (closed ? "Closed" : "Slow traffic"))
        }
    }

    /// Boxes along a line, each small enough for one request (TomTom allows 10,000 square kilometres).
    public static func boxes(_ t: Track, from: Double, to: Double) -> [(w: Double, s: Double, e: Double, n: Double)] {
        stride(from: from, to: min(to, t.length), by: 60_000).map { a in
            let p = stride(from: a, through: min(a + 60_000, to, t.length), by: 1000).map { t.at($0) } + [t.at(min(a + 60_000, to, t.length))]
            return (p.map(\.lon).min()! - 0.05, p.map(\.lat).min()! - 0.05, p.map(\.lon).max()! + 0.05, p.map(\.lat).max()! + 0.05)
        }
    }
}

/// Live conditions, matched to the stretches of one road file.
public struct Conditions: Sendable {
    var closed = Set<Int>(), delay: [Int: Double] = [:]
    public init() {}

    public init(_ all: [Incident], on f: RoadFile) {
        for i in all {
            guard let t = Track(i.line) else { continue }
            var hit: [Int: Double] = [:]; let step = min(60, t.length / 2)
            // The very ends touch junctions, where other roads begin, so they are left out.
            for d in stride(from: step / 2, to: t.length, by: step) {
                let way = bearing(t.at(max(0, d - 10)), t.at(min(t.length, d + 10)))
                for n in f.near(t.at(d), within: 25, limit: 6, where: { _ in true }) {
                    for (e, along) in [(n.edge, n.along), (f.reverse(n.edge) ?? -1, 1 - n.along)] where e >= 0 {
                        guard let s = Track(f.points(e)) else { continue }; let at = along * s.length
                        if abs(Directions.turn(way, bearing(s.at(max(0, at - 10)), s.at(min(s.length, at + 10))))) < 35 { hit[e, default: 0] += step }
                    }
                }
            }
            if i.closed { closed.formUnion(hit.filter { $0.value >= min(40, f.metresOf($0.key) * 0.4) }.keys) }
            // A long jam is shared out over the stretches it covers.
            else { for (e, m) in hit { delay[e] = max(delay[e] ?? 0, i.delay * min(1, min(m, f.metresOf(e)) / t.length)) } }
        }
    }
}

extension Route {
    /// Whether this lies on the route ahead, going the same way.
    public func meets(_ i: Incident, after done: Double) -> Double? {
        guard let l = Track(i.line) else { return nil }
        let p = track.find(l.at(l.length / 2)); guard p.off < 25, p.done > done else { return nil }
        let a = bearing(l.at(max(0, l.length / 2 - 10)), l.at(l.length / 2 + min(10, l.length / 2))), b = bearing(track.at(max(0, p.done - 10)), track.at(min(track.length, p.done + 10)))
        return abs(Directions.turn(a, b)) < 40 ? p.done : nil
    }
}
