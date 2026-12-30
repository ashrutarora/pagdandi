import Bytework
import CoreGraphics
import Foundation

/// The parts of one map square we draw, already grouped by how they are drawn. Coordinates are 0...1.
final class Tile {
    enum Ground: Int, CaseIterable { case green, ice, sand, built }
    enum Road: Int, CaseIterable { case path, small, medium, large, motorway }
    struct Name { var text: String, at: CGPoint, rank: Int, kind: Kind }
    enum Kind { case place, fuel, pass, peak, ref }

    let water = CGMutablePath(), rivers = CGMutablePath(), buildings = CGMutablePath(), rails = CGMutablePath()
    let ground = Ground.allCases.map { _ in CGMutablePath() }, roads = Road.allCases.map { _ in CGMutablePath() }
    var names: [Name] = []

    init(_ d: Data) {
        var r = Reader(d)
        while r.more, let tag = r.varint() { if tag == 26, let x = r.range() { layer(Reader(r.b, x)) } else if !r.skip(tag & 7) { return } }
    }

    private enum Value { case text(String), number(Double), flag(Bool) }

    private func layer(_ input: Reader) {
        var r = input, name = "", keys: [String] = [], values: [Value] = [], features: [Range<Int>] = [], extent = 4096.0
        while r.more, let tag = r.varint() {
            switch tag {
            case 10: guard let x = r.range() else { return }; name = String(decoding: r.b[x], as: UTF8.self)
            case 18: guard let x = r.range() else { return }; features.append(x)
            case 26: guard let x = r.range() else { return }; keys.append(String(decoding: r.b[x], as: UTF8.self))
            case 34: guard let x = r.range() else { return }; values.append(Self.value(Reader(r.b, x)))
            case 40: guard let v = r.varint(), v > 0 else { return }; extent = Double(v)
            default: if !r.skip(tag & 7) { return }
            }
        }
        guard ["water", "landuse", "landcover", "roads", "buildings", "places", "pois"].contains(name) else { return }
        for f in features {
            var q = Reader(r.b, f), tags: Range<Int>?, shape: Range<Int>?, type: UInt64 = 0
            while q.more, let tag = q.varint() {
                switch tag {
                case 18: tags = q.range()
                case 24: type = q.varint() ?? 0
                case 34: shape = q.range()
                default: if !q.skip(tag & 7) { return }
                }
            }
            guard let shape else { continue }
            var has: [String: Value] = [:]
            if let tags { var t = Reader(r.b, tags); while let k = t.varint(), let v = t.varint() { if k < keys.count, v < values.count { has[keys[Int(k)]] = values[Int(v)] } } }
            feature(name, type, has, Reader(r.b, shape), extent)
        }
    }

    private static func value(_ input: Reader) -> Value {
        var r = input
        guard let tag = r.varint() else { return .flag(false) }
        switch tag {
        case 10: return .text(r.range().map { String(decoding: r.b[$0], as: UTF8.self) } ?? "")
        case 21 where r.end - r.at >= 4: return .number(Double(Float(bitPattern: (0..<4).reduce(UInt32(0)) { $0 | UInt32(r.b[r.at + $1]) << (8 * UInt32($1)) })))
        case 25 where r.end - r.at >= 8: return .number(Double(bitPattern: (0..<8).reduce(UInt64(0)) { $0 | UInt64(r.b[r.at + $1]) << (8 * UInt64($1)) }))
        case 48: let v = r.varint() ?? 0; return .number(Double(Int64(bitPattern: v >> 1) ^ -Int64(v & 1)))
        case 56: return .flag(r.varint() == 1)
        default: return .number(Double(Int64(bitPattern: r.varint() ?? 0)))
        }
    }

    private func feature(_ layer: String, _ type: UInt64, _ has: [String: Value], _ shape: Reader, _ extent: Double) {
        func text(_ k: String) -> String? { if case .text(let s)? = has[k], !s.isEmpty { return s }; return nil }
        func number(_ k: String) -> Double? { if case .number(let n)? = has[k] { return n }; return nil }
        let kind = text("kind") ?? "", detail = text("kind_detail") ?? "", title = text("name:en") ?? text("name")
        switch layer {
        case "water": if type == 3 { draw(shape, extent, water, true) } else if type == 2 { draw(shape, extent, rivers, false) }
        case "landuse", "landcover":
            guard type == 3 else { return }
            let g: Ground
            switch kind {
            case "forest", "wood", "park", "national_park", "nature_reserve", "protected_area", "grass", "grassland", "meadow", "orchard", "scrub", "farmland", "golf_course", "garden": g = .green
            case "glacier": g = .ice
            case "sand", "beach": g = .sand
            case "residential", "industrial", "commercial", "urban_area", "aerodrome", "military", "school", "university", "college", "hospital": g = .built
            default: return
            }
            draw(shape, extent, ground[g.rawValue], true)
        case "buildings": if type == 3 { draw(shape, extent, buildings, true) }
        case "roads":
            guard type == 2 else { return }
            if kind == "rail" { draw(shape, extent, rails, false); return }
            let c: Road
            switch (kind, detail) {
            case ("highway", _): c = .motorway
            case ("major_road", "trunk"), ("major_road", "primary"), ("major_road", "trunk_link"), ("major_road", "primary_link"): c = .large
            case ("major_road", _): c = .medium
            case ("minor_road", _): c = .small
            case ("path", _): c = .path
            default: return
            }
            let mid = draw(shape, extent, roads[c.rawValue], false)
            if let ref = text("ref") ?? text("shield_text"), c.rawValue >= Road.medium.rawValue, let mid, inside(mid) { names.append(Name(text: ref, at: mid, rank: 50 - c.rawValue, kind: .ref)) }
        case "places":
            guard let title, let p = point(shape, extent), inside(p), kind == "locality" else { return }
            names.append(Name(text: title, at: p, rank: 20 - Int(number("population_rank") ?? 0), kind: .place))
        case "pois":
            guard let p = point(shape, extent), inside(p) else { return }
            if kind == "fuel" { names.append(Name(text: title ?? "Fuel", at: p, rank: 5, kind: .fuel)) }
            else if kind == "peak" || kind == "mountain_pass" || kind == "saddle", let title { names.append(Name(text: title, at: p, rank: kind == "peak" ? 40 : 4, kind: kind == "peak" ? .peak : .pass)) }
        default: break
        }
    }

    /// Neighbouring squares repeat names near their edges. Only the square that owns the spot keeps it.
    private func inside(_ p: CGPoint) -> Bool { (0..<1).contains(p.x) && (0..<1).contains(p.y) }

    private func point(_ r: Reader, _ extent: Double) -> CGPoint? {
        var r = r; guard let c = r.varint(), c & 7 == 1, let x = r.varint(), let y = r.varint() else { return nil }
        return CGPoint(x: Double(Self.zig(x)) / extent, y: Double(Self.zig(y)) / extent)
    }

    private static func zig(_ v: UInt64) -> Int { Int(Int64(bitPattern: v >> 1) ^ -Int64(v & 1)) }

    @discardableResult private func draw(_ input: Reader, _ extent: Double, _ path: CGMutablePath, _ close: Bool) -> CGPoint? {
        var r = input, x = 0, y = 0, all: [CGPoint] = [], open = false
        while r.more, let c = r.varint() {
            let n = c >> 3
            switch c & 7 {
            case 1, 2:
                guard n <= UInt64(r.end - r.at) else { return nil }
                for _ in 0..<n {
                    guard let dx = r.varint(), let dy = r.varint() else { return nil }
                    x = x &+ Self.zig(dx); y = y &+ Self.zig(dy); let p = CGPoint(x: Double(x) / extent, y: Double(y) / extent); all.append(p)
                    if c & 7 == 1 { path.move(to: p); open = true } else if open { path.addLine(to: p) }
                }
            case 7: if close, open { path.closeSubpath() }
            default: return nil
            }
        }
        return all.isEmpty ? nil : all[all.count / 2]
    }
}
