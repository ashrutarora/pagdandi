import Foundation

public enum Sun {
    /// Height of the sun above the horizon in degrees, good to about half a degree.
    public static func height(_ p: Point, _ unix: Double) -> Double {
        let d = unix / 86400 - 10957.5, g = (357.529 + 0.98560028 * d) * rad, l = (280.459 + 0.98564736 * d) * rad + (1.915 * sin(g) + 0.020 * sin(2 * g)) * rad, e = 23.439 * rad
        let up = asin(sin(e) * sin(l)), across = atan2(cos(e) * sin(l), cos(l)), star = (18.697374558 + 24.06570982441908 * d).truncatingRemainder(dividingBy: 24) * 15 * rad + p.lon * rad
        return asin(sin(p.lat * rad) * sin(up) + cos(p.lat * rad) * cos(up) * cos(star - across)) / rad
    }
}
