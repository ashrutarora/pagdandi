import DashCore
import Foundation

/// Finds a place in whatever another app shares: a Google or Apple Maps link, a geo: link, or plain coordinates.
public enum SharedPlace: Equatable, Sendable {
    case point(Point, name: String?)
    /// Short links hold no place. The app must open them and read where they lead.
    case follow(URL)
    case words(String)

    public static func read(_ text: String) -> SharedPlace? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines); if t.isEmpty { return nil }
        if let r = t.range(of: #"(https?://|geo:)\S+"#, options: .regularExpression), let u = URL(string: String(t[r])) { return link(u, t) }
        if let p = pair(t, #"^\s*\(?(-?\d{1,2}\.\d+)\s*°?\s*N?\s*,\s*(-?\d{1,3}\.\d+)\s*°?\s*E?\)?\s*$"#) { return .point(p, name: nil) }
        return .words(t)
    }

    /// Google puts the pin itself in `!3d..!4d..`. The numbers after `@` are only where the map was looking, so they come last.
    public static func link(_ u: URL, _ whole: String = "") -> SharedPlace? {
        let s = u.absoluteString.removingPercentEncoding ?? u.absoluteString, host = u.host ?? ""
        let q = Dictionary((URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, ($0.value ?? "").replacingOccurrences(of: "+", with: " ")) }, uniquingKeysWith: { a, _ in a })
        if u.scheme == "geo" { return pair(s, #"[?&]q=(-?\d+\.?\d*),(-?\d+\.?\d*)"#).map { .point($0, name: nil) } ?? pair(s, #"geo:(-?\d+\.?\d*),(-?\d+\.?\d*)"#).flatMap { $0 == Point(0, 0) ? nil : .point($0, name: nil) } }
        if ["maps.app.goo.gl", "goo.gl", "maps.apple", "g.co"].contains(host) { return .follow(u) }
        let trusted = host == "google.com" || host.hasPrefix("maps.google.") || host.hasPrefix("www.google.") || host == "maps.apple.com"
        guard trusted else { return nil }
        var name: String?
        if let r = s.range(of: #"/place/[^/@?]+"#, options: .regularExpression) { name = s[r].dropFirst(7).replacingOccurrences(of: "+", with: " ") }
        name = name ?? q["name"] ?? (host == "maps.apple.com" ? q["q"] : nil)
        if let n = name, pair(n, #"^(-?\d+\.\d+),\s*(-?\d+\.\d+)$"#) != nil { name = nil }
        if let p = pair(s, #"!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)"#, last: true) { return .point(p, name: name) }
        for k in ["destination", "daddr", "coordinate", "ll", "q", "query"] { if let v = q[k], let p = pair(v, #"^(?:loc:)?\s*(-?\d+\.\d+),\s*(-?\d+\.\d+)$"#) { return .point(p, name: name) } }
        if let n = name ?? q["destination"] ?? q["daddr"] ?? q["q"] ?? q["query"], !n.isEmpty { return .words(n) }
        return pair(s, #"@(-?\d+\.\d+),(-?\d+\.\d+)"#).map { .point($0, name: nil) }
    }

    /// Looks for the pin inside the page a short link leads to.
    public static func page(_ html: String) -> Point? { pair(html, #"!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)"#) ?? pair(html, #"[?&;]ll=(-?\d+\.\d+)(?:,|%2C)(-?\d+\.\d+)"#) }

    private static func pair(_ s: String, _ pattern: String, last: Bool = false) -> Point? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let all = re.matches(in: s, range: NSRange(s.startIndex..., in: s))
        guard let m = last ? all.last : all.first, let a = Range(m.range(at: 1), in: s), let b = Range(m.range(at: 2), in: s), let la = Double(s[a]), let lo = Double(s[b]), abs(la) <= 90, abs(lo) <= 180 else { return nil }
        return Point(la, lo)
    }
}
