import DashCore
import Foundation

public enum Tongue: String, CaseIterable, Sendable {
    case english = "en-IN", hindi = "hi-IN"

    func distance(_ m: Double) -> String {
        let hi = self == .hindi
        if m < 950 { let r = m < 100 ? Int((m / 10).rounded()) * 10 : Int((m / 50).rounded()) * 50; return hi ? "\(r) मीटर" : "\(r) metres" }
        let k = (m / 100).rounded() / 10, n = k >= 10 || k == k.rounded() ? "\(Int(k.rounded()))" : "\(k)"
        return hi ? "\(n) किलोमीटर" : n == "1" ? "1 kilometre" : "\(n) kilometres"
    }

    func action(_ s: Step) -> String {
        let road = !s.name.isEmpty ? s.name : s.ref, hi = self == .hindi
        if let e = s.exit {
            if hi { return "गोल चक्कर से \(["", "पहला", "दूसरा", "तीसरा", "चौथा", "पाँचवाँ", "छठा"][safe: e] ?? "\(e)वाँ") रास्ता लें" }
            return "at the roundabout, take the \(["", "first", "second", "third", "fourth", "fifth", "sixth"][safe: e] ?? "\(e)th") exit" + (road.isEmpty ? "" : " onto \(road)")
        }
        let words: (String, String)
        switch Turn(rawValue: s.turn) {
        case .left: words = ("turn left", "बाएँ मुड़ें"); case .right: words = ("turn right", "दाएँ मुड़ें")
        case .sharpLeft: words = ("turn sharp left", "तेज़ बाएँ मुड़ें"); case .sharpRight: words = ("turn sharp right", "तेज़ दाएँ मुड़ें")
        case .slightLeft: words = ("keep left", "बाईं ओर रहें"); case .slightRight: words = ("keep right", "दाईं ओर रहें")
        case .uTurnLeft, .uTurnRight: words = ("make a U-turn", "यू-टर्न लें"); case .arrive: return hi ? "आप पहुँच जाएँगे" : "you will arrive"
        case .straight: words = ("go straight", "सीधे जाएँ"); case nil: words = ("enter the roundabout", "गोल चक्कर में जाएँ")
        }
        return hi ? words.1 : words.0 + (road.isEmpty ? "" : " onto \(road)")
    }

    func ahead(_ s: Step, _ m: Double) -> String { self == .hindi ? "\(distance(m)) बाद \(action(s))" : "In \(distance(m)), \(action(s))" }
    func now(_ s: Step, then: Step?) -> String { let a = action(s), f = self == .hindi ? a : a.prefix(1).uppercased() + a.dropFirst(); return f + (then.map { self == .hindi ? ", फिर \(action($0))" : ", then \(action($0))" } ?? "") }
    func carryOn(_ m: Double) -> String { self == .hindi ? "\(distance(m)) तक सीधे चलते रहें" : "Continue for \(distance(m))" }
    var arrived: String { self == .hindi ? "आप पहुँच गए हैं" : "You have arrived" }
    public var closedAhead: String { self == .hindi ? "आगे रास्ता बंद है, नया रास्ता ढूँढ रहे हैं" : "Road closed ahead. Finding a new route" }
    public var slowAhead: String { self == .hindi ? "आगे जाम है, बेहतर रास्ता देख रहे हैं" : "Slow traffic ahead. Looking for a better route" }
    public var rerouting: String { self == .hindi ? "नया रास्ता ढूँढ रहे हैं" : "Finding a new route" }
}

extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

/// Follows a ride: where you are on the route, what the dash should show, and what to say.
public final class Guide {
    public struct Fix: Sendable {
        public var at: Point, speed: Double, course: Double?, accuracy: Double, time: Double
        /// Speed in metres a second, time in seconds.
        public init(at: Point, speed: Double, course: Double?, accuracy: Double, time: Double) { self.at = at; self.speed = speed; self.course = course; self.accuracy = accuracy; self.time = time }
    }
    public struct Update: Sendable {
        public var done: Double, at: Point, heading: Double?, card: Card, limit: Int, say: [String], needsRoute: Bool, arrived: Bool, secondsLeft: Double
    }

    public let route: Route
    public var tongue: Tongue
    private var last: Double?, told: [Int: Int] = [:], strayed: Double?, wrongWay: Double?, finished = false, carried = Set<Int>()

    public init(_ r: Route, tongue: Tongue = .english) { route = r; self.tongue = tongue }

    /// `minute` is the clock time in minutes after midnight, for the arrival time.
    public func update(_ f: Fix, minute: Int) -> Update {
        let place = route.track.find(f.at, last: last), loose = max(35, min(100, f.accuracy * 1.5)), on = place.off <= loose
        if on { last = place.done; strayed = nil } else if f.accuracy < 80, strayed == nil { strayed = f.time }
        // Riding the wrong way along the route also needs a new one.
        let along = bearing(route.track.at(max(0, place.done - 8)), route.track.at(min(route.metres, place.done + 8)))
        if on, let c = f.course, f.speed > 4, abs(Directions.turn(along, c)) > 130 { if wrongWay == nil { wrongWay = f.time } } else { wrongWay = nil }
        let done = last ?? place.done, left = route.metres - done
        let i = route.steps.firstIndex { $0.at > done + 4 } ?? route.steps.count - 1, step = route.steps[i], gap = max(0, step.at - done)

        var say: [String] = []
        if !finished, on, left < 30 { finished = true; say.append(tongue.arrived) }
        if !finished, on {
            let close = max(45, f.speed * 5), soon = max(280, f.speed * 22), early = 2000.0, level = gap <= close ? 3 : gap <= soon ? 2 : gap <= early ? 1 : 0
            let start = i > 0 ? route.steps[i - 1].at : 0
            if level > told[i, default: 0] {
                told[i] = level
                if level == 3 { let n = route.steps[safe: i + 1]; say.append(tongue.now(step, then: n.flatMap { $0.at - step.at < 160 && $0.turn != Turn.arrive.rawValue ? $0 : nil })) }
                else if level == 2 || step.at - start > 4000 && f.speed > 12 { say.append(tongue.ahead(step, gap)) }
            } else if level == 0, gap > 3000, carried.insert(i).inserted { say.append(tongue.carryOn(gap)) }
        }
        let seconds = route.secondsLeft(from: done), name = !step.name.isEmpty ? step.name : step.ref
        let card = Card(title: name.isEmpty ? "Pagdandi" : name, turn: step.turn, toTurn: Int(gap), toEnd: Int(left), arriveAt: minute + Int(seconds / 60))
        let lost = strayed.map { f.time - $0 >= 4 && f.speed > 1.5 } ?? false, back = wrongWay.map { f.time - $0 >= 6 } ?? false
        return Update(done: done, at: on ? place.at : f.at, heading: on && f.speed > 1 && wrongWay == nil ? along : f.course, card: card, limit: on ? route.limit(at: done) : 0, say: say, needsRoute: !finished && (lost || back), arrived: finished, secondsLeft: seconds)
    }
}
