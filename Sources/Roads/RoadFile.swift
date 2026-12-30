import DashCore
import Foundation

/// What kind of road, biggest first.
public enum RoadClass: UInt32, Sendable { case motorway, trunk, primary, secondary, tertiary, unclassified, residential, service, track, ferry }

/// Facts about one direction of one stretch of road, packed in 32 bits.
public struct RoadInfo: Sendable {
    public var bits: UInt32
    public init(_ b: UInt32) { bits = b }
    public init(kind: RoadClass, speed: Int, limit: Int) { bits = UInt32(min(255, max(3, speed))) | kind.rawValue << 8 | UInt32(min(31, limit / 5)) << 27 }
    public static let roundabout: UInt32 = 1 << 12, link: UInt32 = 1 << 13, unpaved: UInt32 = 1 << 14, expressway: UInt32 = 1 << 15, restricted: UInt32 = 1 << 16, lastResort: UInt32 = 1 << 17
    /// Part of a small network joined to nothing else, such as roads inside a closed campus.
    public static let island: UInt32 = 1 << 18
    public var speed: Double { Double(bits & 255) / 3.6 }
    public var kind: RoadClass { RoadClass(rawValue: bits >> 8 & 15) ?? .service }
    /// Signposted limit in km/h, 0 when unknown.
    public var limit: Int { Int(bits >> 27) * 5 }
    public func has(_ f: UInt32) -> Bool { bits & f != 0 }
}

public struct Place: Sendable {
    public enum Kind: UInt32, Sendable { case city, town, village, area, pass, fuel, hospital, stay, food, sight, repair, cash, station, other }
    public var name: String, detail: String, at: Point, kind: Kind, away: Double?
}

/// Roads and places of a region in one file, read in place. Sections are flat arrays, little-endian.
public final class RoadFile {
    public static let magic = Array("PAGROAD1".utf8), sections = 16
    let data: NSData
    let nodes: UnsafeBufferPointer<Int32>, first, to, shape, length, info, name, cells, cellStart, cellItems: UnsafeBufferPointer<UInt32>
    let turns: UnsafeBufferPointer<UInt8>, shapes, strings, fold, placeText: UnsafeBufferPointer<UInt8>
    let bans: UnsafeBufferPointer<UInt64>, places: UnsafeBufferPointer<UInt32>

    public var nodeCount: Int { nodes.count / 2 }
    public var edgeCount: Int { to.count }
    public var placeCount: Int { places.count / 5 }

    public init?(_ url: URL) {
        guard let d = try? NSData(contentsOf: url, options: .alwaysMapped), d.length >= 8 + Self.sections * 16 else { return nil }
        let base = d.bytes
        guard Array(UnsafeRawBufferPointer(start: base, count: 8)) == Self.magic else { return nil }
        var ok = true
        func section<T>(_ i: Int, _: T.Type) -> UnsafeBufferPointer<T> {
            let at = base.loadUnaligned(fromByteOffset: 8 + i * 16, as: UInt64.self), n = base.loadUnaligned(fromByteOffset: 16 + i * 16, as: UInt64.self)
            guard at % 8 == 0, at <= UInt64(d.length), n <= UInt64(d.length) - at, n % UInt64(MemoryLayout<T>.size) == 0 else { ok = false; return UnsafeBufferPointer(start: nil, count: 0) }
            return UnsafeBufferPointer(start: (base + Int(at)).assumingMemoryBound(to: T.self), count: Int(n) / MemoryLayout<T>.size)
        }
        data = d
        nodes = section(0, Int32.self); first = section(1, UInt32.self); to = section(2, UInt32.self); shape = section(3, UInt32.self); length = section(4, UInt32.self)
        info = section(5, UInt32.self); name = section(6, UInt32.self); turns = section(7, UInt8.self); shapes = section(8, UInt8.self); strings = section(9, UInt8.self)
        cells = section(10, UInt32.self); cellStart = section(11, UInt32.self); cellItems = section(12, UInt32.self); bans = section(13, UInt64.self)
        places = section(14, UInt32.self)
        let words = section(15, UInt8.self) // display text, then search text; the split is in the first four bytes
        guard ok, words.count >= 4 else { return nil }
        let cut = Int(UInt32(words[0]) | UInt32(words[1]) << 8 | UInt32(words[2]) << 16 | UInt32(words[3]) << 24)
        let edgeTotal = to.count, sizes = [shape.count, length.count, info.count, name.count, turns.count / 2]
        guard cut >= 4, cut <= words.count, first.count == nodes.count / 2 + 1, Int(first.last!) == to.count, sizes.allSatisfy({ $0 == edgeTotal }), cellStart.count == cells.count + 1 else { return nil }
        placeText = UnsafeBufferPointer(rebasing: words[4..<cut]); fold = UnsafeBufferPointer(rebasing: words[cut...])
    }

    func node(_ n: Int) -> Point { Point(Double(nodes[2 * n]) / 1e6, Double(nodes[2 * n + 1]) / 1e6) }
    func out(_ n: Int) -> Range<Int> { Int(first[n])..<Int(first[n + 1]) }
    func facts(_ e: Int) -> RoadInfo { RoadInfo(info[e]) }
    func metresOf(_ e: Int) -> Double { Double(length[e]) / 10 }
    /// The same stretch in the other direction shares its shape.
    func sameStretch(_ a: Int, _ b: Int) -> Bool { shape[a] & 0x7FFF_FFFF == shape[b] & 0x7FFF_FFFF }
    func from(_ e: Int) -> Int { var lo = 0, hi = nodeCount; while lo < hi { let m = (lo + hi) / 2; if first[m + 1] <= UInt32(e) { lo = m + 1 } else { hi = m } }; return lo }
    /// Compass direction at the start or the end of a stretch.
    func heading(_ e: Int, end: Bool) -> Double { Double(turns[2 * e + (end ? 1 : 0)]) * 360 / 256 }
    func banned(_ a: Int, _ b: Int) -> Bool {
        guard info[a] & RoadInfo.restricted != 0 else { return false }
        let k = UInt64(a) << 32 | UInt64(b); var lo = 0, hi = bans.count
        while lo < hi { let m = (lo + hi) / 2; if bans[m] < k { lo = m + 1 } else { hi = m } }
        return lo < bans.count && bans[lo] == k
    }

    /// Road name and number.
    func label(_ e: Int) -> (name: String, ref: String) {
        let at = Int(name[e]); guard at > 0, at + 2 <= strings.count else { return ("", "") }
        let n = Int(strings[at]) | Int(strings[at + 1]) << 8; guard at + 2 + n <= strings.count else { return ("", "") }
        let p = String(decoding: strings[(at + 2)..<(at + 2 + n)], as: UTF8.self).split(separator: "\u{0}", maxSplits: 1, omittingEmptySubsequences: false)
        return (String(p[0]), p.count > 1 ? String(p[1]) : "")
    }

    /// All points of a stretch, ends included, in driving order.
    func points(_ e: Int) -> [Point] {
        let a = from(e), b = Int(to[e]), back = shape[e] >> 31 == 1, start = back ? b : a
        var at = Int(shape[e] & 0x7FFF_FFFF), lat = nodes[2 * start], lon = nodes[2 * start + 1]
        func varint() -> UInt32 { var v: UInt32 = 0, s: UInt32 = 0; while at < shapes.count, s < 32 { let c = shapes[at]; at += 1; v |= UInt32(c & 127) << s; if c < 128 { break }; s += 7 }; return v }
        var p = [node(start)]; let n = min(Int(varint()), shapes.count)
        for _ in 0..<n { let y = varint(), x = varint(); lat &+= Int32(bitPattern: y >> 1) ^ -Int32(y & 1); lon &+= Int32(bitPattern: x >> 1) ^ -Int32(x & 1); p.append(Point(Double(lat) / 1e6, Double(lon) / 1e6)) }
        p.append(node(back ? a : b)); return back ? p.reversed() : p
    }

    public static func cell(_ lat: Double, _ lon: Double) -> UInt32 { UInt32((lat + 90) * 100) * 36000 + UInt32((lon + 180) * 100) }

    /// Whether this file has any roads around here.
    public func covers(_ p: Point) -> Bool {
        for a in -2...2 { for b in -2...2 {
            let k = Self.cell(p.lat + Double(a) / 100, p.lon + Double(b) / 100); var lo = 0, hi = cells.count
            while lo < hi { let m = (lo + hi) / 2; if cells[m] < k { lo = m + 1 } else { hi = m } }
            if lo < cells.count, cells[lo] == k { return true }
        } }
        return false
    }

    /// Nearby stretches (one direction of each), nearest first, with how far along you are.
    func near(_ p: Point, within: Double, limit: Int = 8, where ok: (RoadInfo) -> Bool) -> [(edge: Int, off: Double, along: Double)] {
        let dy = within / 111_195, dx = dy / max(0.1, cos(p.lat * .pi / 180)); var seen = Set<UInt32>(), out: [(edge: Int, off: Double, along: Double)] = []
        for la in Int((p.lat - dy + 90) * 100)...Int((p.lat + dy + 90) * 100) {
            for lo in Int((p.lon - dx + 180) * 100)...Int((p.lon + dx + 180) * 100) {
                let k = UInt32(la * 36000 + lo); var a = 0, b = cells.count
                while a < b { let m = (a + b) / 2; if cells[m] < k { a = m + 1 } else { b = m } }
                guard a < cells.count, cells[a] == k else { continue }
                for i in Int(cellStart[a])..<Int(cellStart[a + 1]) where seen.insert(cellItems[i]).inserted {
                    let e = Int(cellItems[i]); guard ok(facts(e)), let t = Track(points(e)) else { continue }
                    let f = t.find(p); if f.off <= within { out.append((e, f.off, f.done / t.length)) }
                }
            }
        }
        return Array(out.sorted { $0.off < $1.off }.prefix(limit))
    }

    /// The opposite direction of a stretch, when it may be ridden.
    func reverse(_ e: Int) -> Int? { let a = from(e); return out(Int(to[e])).first { $0 != e && sameStretch($0, e) && Int(to[$0]) == a } }

    // MARK: Places

    public static func folded(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en")).map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined().split(separator: " ").joined(separator: " ") }

    /// Finds places whose words start with what was typed. Big and near places come first.
    public func search(_ text: String, near p: Point?, limit: Int = 20) -> [Place] {
        let words = Self.folded(text).split(separator: " ").map { Array($0.utf8) }; guard let lead = words.max(by: { $0.count < $1.count }), !fold.isEmpty else { return [] }
        var hits: [(Double, Int)] = [], at = 0; let base = UnsafeRawPointer(fold.baseAddress!), whole = Array(Self.folded(text).utf8)
        while at < fold.count, let f = memmem(base + at, fold.count - at, lead, lead.count) {
            let i = UnsafeRawPointer(f) - base; at = i + 1
            guard i == 0 || fold[i - 1] == 0 || fold[i - 1] == 32 else { continue }
            var lo = 0, hi = placeCount; while lo < hi { let m = (lo + hi) / 2; if Int(places[5 * m + 3]) <= i { lo = m + 1 } else { hi = m } }
            let r = lo - 1, s = Int(places[5 * r + 3]), e = r + 1 < placeCount ? Int(places[5 * r + 8]) : fold.count
            at = e
            guard words.allSatisfy({ w in w == lead || Self.has(fold, s, e, w) }) else { continue }
            let kind = places[5 * r + 4] & 255, weight = Double(places[5 * r + 4] >> 8)
            var score = Double(kind) * 1.5 - weight
            if e - 1 - s >= whole.count, fold[s..<(s + whole.count)].elementsEqual(whole) { score -= fold[s + whole.count] == 0 || fold[s + whole.count] == 32 ? 8 : 3 }
            if let p { score += log2(1 + metres(p, spot(r)) / 5000) * 2 }
            hits.append((score, r))
        }
        return hits.sorted { $0.0 < $1.0 }.prefix(limit).map { place($0.1, p) }
    }

    /// The nearest places of a kind, such as fuel.
    public func nearest(_ kind: Place.Kind, to p: Point, limit: Int = 10, within: Double = 100_000) -> [Place] {
        (0..<placeCount).lazy.filter { self.places[5 * $0 + 4] & 255 == kind.rawValue }.map { (metres(p, self.spot($0)), $0) }.filter { $0.0 < within }.sorted { $0.0 < $1.0 }.prefix(limit).map { place($0.1, p) }
    }

    private static func has(_ b: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int, _ w: [UInt8]) -> Bool {
        var i = s
        while i + w.count <= e { if i == s || b[i - 1] == 32 || b[i - 1] == 0, b[i..<(i + w.count)].elementsEqual(w) { return true }; i += 1 }
        return false
    }
    private func spot(_ r: Int) -> Point { Point(Double(Int32(bitPattern: places[5 * r])) / 1e6, Double(Int32(bitPattern: places[5 * r + 1])) / 1e6) }
    private func place(_ r: Int, _ p: Point?) -> Place {
        let s = Int(places[5 * r + 2]), e = r + 1 < placeCount ? Int(places[5 * r + 7]) : placeText.count
        let t = String(decoding: placeText[s..<e], as: UTF8.self).split(separator: "\u{0}", omittingEmptySubsequences: false).map(String.init), at = spot(r)
        return Place(name: t[0], detail: t.count > 1 ? t[1] : "", at: at, kind: Place.Kind(rawValue: places[5 * r + 4] & 255) ?? .other, away: p.map { metres($0, at) })
    }
}
