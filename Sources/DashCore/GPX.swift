import Foundation

/// Reads the lines out of a GPX file: tracks, or routes when there are no tracks.
public final class GPX: NSObject, XMLParserDelegate {
    public private(set) var name: String?
    public private(set) var tracks: [Track] = []
    private var routes: [Track] = [], line: [Point]?, text = "", path: [String] = []

    public static func read(_ data: Data) -> GPX {
        let g = GPX(), p = XMLParser(data: data); p.delegate = g; p.shouldResolveExternalEntities = false; p.parse()
        if g.tracks.isEmpty { g.tracks = g.routes }
        return g
    }

    private func bare(_ n: String) -> String { n.split(separator: ":").last.map(String.init) ?? n }

    public func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        let n = bare(e); path.append(n); text = ""
        if n == "trkseg" || n == "rte" { line = [] }
        if n == "trkpt" || n == "rtept", let la = Double(a["lat"] ?? ""), let lo = Double(a["lon"] ?? ""), abs(la) <= 90, abs(lo) <= 180 { line?.append(Point(la, lo)) }
    }
    public func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
    public func parser(_ p: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }
    public func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        let n = bare(e)
        if n == "name", name == nil, let parent = path.dropLast().last, ["metadata", "trk", "rte", "gpx"].contains(parent) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { name = t }
        }
        if n == "trkseg", let t = Track(line ?? []) { tracks.append(t) }
        if n == "rte", let t = Track(line ?? []) { routes.append(t) }
        if n == "trkseg" || n == "rte" { line = nil }
        path.removeLast()
    }
}
