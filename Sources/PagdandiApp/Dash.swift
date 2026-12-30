import CoreGraphics
import DashCore
import DashMap
import Foundation

/// What the dash should show right now. The ride writes it, the picture loop reads it, on different threads.
final class DashScreen {
    struct Shown { var scene = Scene(at: Point(20.6, 78.9), metresAcross: 900), page: Page?, speed = 0.0, time = 0.0, onRoute = false }
    private let lock = NSLock(); private var shown = Shown(), files: [MapFile] = [], fresh = true
    private var painter = Painter([]), heading: Double?

    func set(_ s: Shown) { lock.lock(); shown = s; lock.unlock() }
    func set(_ f: [MapFile]) { lock.lock(); files = f; fresh = true; lock.unlock() }

    /// Moves the position on between GPS fixes, which come once a second, so the map glides.
    func draw(_ g: CGContext, _ now: Double = Date().timeIntervalSince1970) {
        lock.lock(); var s = shown; if fresh { painter = Painter(files); fresh = false }; lock.unlock()
        if let p = s.page { p.draw(night: s.scene.night, turnCard: s.scene.turnCard, in: g); return }
        let ahead = s.speed > 1 ? s.speed * min(1.5, max(0, now - s.time)) : 0
        if ahead > 0 {
            if s.onRoute, let t = s.scene.route { s.scene.done = min(t.length, s.scene.done + ahead); s.scene.at = t.at(s.scene.done); s.scene.heading = bearing(t.at(max(0, s.scene.done - 4)), t.at(min(t.length, s.scene.done + 14))) }
            else { let r = s.scene.heading * .pi / 180; s.scene.at = Point(s.scene.at.lat + cos(r) * ahead / 111_195, s.scene.at.lon + sin(r) * ahead / 111_195 / cos(s.scene.at.lat * .pi / 180)) }
        }
        let want = s.scene.heading, turn = (want - (heading ?? want) + 540).truncatingRemainder(dividingBy: 360) - 180
        heading = ((heading ?? want) + turn * 0.45 + 360).truncatingRemainder(dividingBy: 360); s.scene.heading = heading!
        painter.draw(s.scene, in: g)
    }
}
