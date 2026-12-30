import DashCore
import Foundation

/// Decides where a rider needs telling, and what. Saying too much is as bad as saying too little.
struct Directions {
    let f: RoadFile, chain: [Int], starts: [Double], length: Double
    init(_ f: RoadFile, _ chain: [Int], _ starts: [Double], _ length: Double) { self.f = f; self.chain = chain; self.starts = starts; self.length = length }

    static func turn(_ from: Double, _ to: Double) -> Double { (to - from + 540).truncatingRemainder(dividingBy: 360) - 180 }

    static func code(_ t: Double) -> Turn {
        switch abs(t) {
        case ..<22: return .straight
        case ..<52: return t > 0 ? .slightRight : .slightLeft
        case ..<122: return t > 0 ? .right : .left
        case ..<168: return t > 0 ? .sharpRight : .sharpLeft
        default: return t > 0 ? .uTurnRight : .uTurnLeft
        }
    }

    func steps() -> [Step] {
        var out: [Step] = [], i = 1
        while i < chain.count {
            let e = chain[i - 1], x = chain[i], a = f.facts(e), b = f.facts(x), at = starts[i]
            if b.has(RoadInfo.roundabout), !a.has(RoadInfo.roundabout) {
                var exit = 0, j = i
                while j < chain.count, f.facts(chain[j]).has(RoadInfo.roundabout) {
                    // Count the roads you could leave by at the end of each piece of the circle.
                    exit += f.out(Int(f.to[chain[j]])).contains { !f.facts($0).has(RoadInfo.roundabout) } ? 1 : 0; j += 1
                }
                let done = j < chain.count, l = done ? f.label(chain[j]) : ("", "")
                out.append(Step(at: at, turn: Turn.roundabout(exit: done ? max(1, exit) : nil), name: l.0, ref: l.1, exit: done ? max(1, exit) : nil))
                i = j + 1; continue
            }
            defer { i += 1 }
            let way = f.heading(e, end: true), t = Self.turn(way, f.heading(x, end: false)), l = f.label(x), was = f.label(e)
            if f.sameStretch(e, x) { out.append(Step(at: at, turn: Turn.uTurnRight.rawValue, name: l.name, ref: l.ref, exit: nil)); continue }
            let others = f.out(Int(f.to[e])).filter { $0 != x && !f.sameStretch($0, e) }
            if others.isEmpty { continue }
            let same = !l.name.isEmpty && l.name == was.name || !l.ref.isEmpty && l.ref == was.ref
            let rivals = others.map { (abs(Self.turn(way, f.heading($0, end: false))), f.facts($0)) }
            let bigRival = rivals.contains { $0.1.kind.rawValue <= b.kind.rawValue }
            if abs(t) < 22 {
                // Straight on needs saying only when a road at least as big leaves at nearly the same angle.
                guard let r = others.first(where: { abs(Self.turn(way, f.heading($0, end: false))) < 22 && f.facts($0).kind.rawValue <= b.kind.rawValue }) else { continue }
                let side = Self.turn(f.heading(r, end: false), f.heading(x, end: false))
                out.append(Step(at: at, turn: (side > 0 ? Turn.slightRight : .slightLeft).rawValue, name: l.name, ref: l.ref, exit: nil)); continue
            }
            // A bend in the same road, where everything else is smaller and nothing else goes straighter, is not a turn.
            if !bigRival, same || b.kind == a.kind, !rivals.contains(where: { $0.0 < abs(t) - 10 && $0.1.kind.rawValue <= b.kind.rawValue + 1 }) { continue }
            if same, abs(t) < 52, !rivals.contains(where: { $0.0 < abs(t) }) { continue }
            out.append(Step(at: at, turn: Self.code(t).rawValue, name: l.name, ref: l.ref, exit: nil))
        }
        out.append(Step(at: length, turn: Turn.arrive.rawValue, name: "", ref: "", exit: nil))
        return out
    }
}
