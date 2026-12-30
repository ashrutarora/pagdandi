import Foundation

public struct Point: Equatable, Hashable, Sendable {
    public var lat: Double, lon: Double
    public init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
}

let earth = 6_371_008.8, rad = Double.pi / 180

public func metres(_ a: Point, _ b: Point) -> Double {
    let s = sin((b.lat - a.lat) * rad / 2), t = sin((b.lon - a.lon) * rad / 2)
    return 2 * earth * asin(min(1, (s * s + cos(a.lat * rad) * cos(b.lat * rad) * t * t).squareRoot()))
}

/// Compass direction from `a` to `b`, 0 to 360.
public func bearing(_ a: Point, _ b: Point) -> Double {
    let d = (b.lon - a.lon) * rad
    let v = atan2(sin(d) * cos(b.lat * rad), cos(a.lat * rad) * sin(b.lat * rad) - sin(a.lat * rad) * cos(b.lat * rad) * cos(d)) / rad
    return (v + 360).truncatingRemainder(dividingBy: 360)
}

func east(_ d: Double) -> Double { d > 180 ? d - 360 : d < -180 ? d + 360 : d }

/// A line to follow, such as a GPX track or a planned route.
public struct Track: Sendable {
    /// Where you are along it: metres done, metres off to the side, the nearest point on it, metres left.
    public struct Place: Sendable { public var done: Double, off: Double, at: Point, left: Double }

    public let points: [Point], sums: [Double]
    public var length: Double { sums.last! }

    public init?(_ raw: [Point]) {
        var p: [Point] = []; for x in raw where x != p.last { p.append(x) }
        guard p.count > 1 else { return nil }
        points = p; var s = [0.0]; for i in 1..<p.count { s.append(s[i - 1] + metres(p[i - 1], p[i])) }; sums = s
    }

    /// Finds you on the line. Mountain roads fold back beside themselves and trips return the way they came,
    /// so being close is not enough: places far from the `last` known distance must be clearly nearer to win.
    public func find(_ p: Point, last: Double? = nil) -> Place {
        var best = Place(done: 0, off: .infinity, at: points[0], left: length), score = Double.infinity
        let ky = earth * rad, kx = ky * cos(p.lat * rad)
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let ax = east(a.lon - p.lon) * kx, ay = (a.lat - p.lat) * ky, dx = east(b.lon - a.lon) * kx, dy = (b.lat - a.lat) * ky
            let q = dx * dx + dy * dy, t = q == 0 ? 0 : min(1, max(0, -(ax * dx + ay * dy) / q))
            let off = hypot(ax + t * dx, ay + t * dy), done = sums[i] + t * (sums[i + 1] - sums[i])
            var jump = 0.0
            if let l = last { jump = done < l ? (l - done) * 0.5 : max(0, done - l - 60) * 0.3 }
            let s = off + min(jump, 120)
            if s < score { score = s; best = Place(done: done, off: off, at: Point(a.lat + t * (b.lat - a.lat), a.lon + t * east(b.lon - a.lon)), left: length - done) }
        }
        return best
    }

    /// The first point at or beyond this distance.
    public func index(after done: Double) -> Int {
        var lo = 0, hi = sums.count
        while lo < hi { let m = (lo + hi) / 2; if sums[m] < done { lo = m + 1 } else { hi = m } }
        return lo
    }

    public func at(_ done: Double) -> Point {
        let d = min(max(0, done), length), i = min(points.count - 1, max(1, index(after: d))), a = points[i - 1], b = points[i]
        let t = (d - sums[i - 1]) / (sums[i] - sums[i - 1])
        return Point(a.lat + t * (b.lat - a.lat), a.lon + t * east(b.lon - a.lon))
    }
}
