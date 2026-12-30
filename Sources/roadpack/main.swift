// roadpack <input.osm.pbf> <output.roads> [west,south,east,north]
import DashCore
import Foundation
import Roads

let args = CommandLine.arguments
guard args.count >= 3, let osm = OSMFile(args[1]) else { print("roadpack <input.osm.pbf> <output.roads> [west,south,east,north]"); exit(2) }
let began = Date()
/// Only what lies inside this box is kept, in millionths of a degree.
let box = args.count > 3 ? args[3].split(separator: ",").compactMap { Double($0) }.map { Int32($0 * 1e6) } : [-180_000_000, -90_000_000, 180_000_000, 90_000_000]
guard box.count == 4 else { print("the box needs four numbers"); exit(2) }
func say(_ s: String) { print(String(format: "%6.1f s  ", Date().timeIntervalSince(began)) + s); fflush(stdout) }

struct Way { var id: Int64, refs: [Int64], fwd: UInt32, back: UInt32, label: String }
struct Spot { var lat: Int32, lon: Int32, kind: Place.Kind, weight: Int, name: String, extra: String, node: Int64 }

/// Riding speed and rules for a motorcycle. nil means it may not or cannot be ridden.
func road(_ t: [String: String]) -> (UInt32, UInt32)? {
    guard let h = t["highway"] ?? (t["route"] == "ferry" ? "ferry" : nil) else { return nil }
    let kinds: [String: (RoadClass, Int)] = ["motorway": (.motorway, 80), "trunk": (.trunk, 60), "primary": (.primary, 52), "secondary": (.secondary, 44), "tertiary": (.tertiary, 37),
        "unclassified": (.unclassified, 28), "residential": (.residential, 21), "living_street": (.residential, 12), "road": (.unclassified, 22), "service": (.service, 14), "track": (.track, 14), "ferry": (.ferry, 10)]
    let base = h.hasSuffix("_link") ? String(h.dropLast(5)) : h
    guard var (kind, speed) = kinds[base] else { return nil }
    // The most specific rule wins: motorcycle, then motor vehicles, then everyone.
    let rule = t["motorcycle"] ?? t["motor_vehicle"] ?? t["vehicle"] ?? t["access"] ?? "yes"
    if ["no", "private", "agricultural", "forestry", "military", "emergency"].contains(rule) || t["area"] == "yes" || t["construction"] != nil && h == "construction" { return nil }
    if t["service"] == "parking_aisle" || t["service"] == "drive-through" { speed = 8 }
    var flags: UInt32 = 0
    if h.hasSuffix("_link") { flags |= RoadInfo.link; speed = min(speed, 38) }
    if ["roundabout", "circular"].contains(t["junction"] ?? "") { flags |= RoadInfo.roundabout; speed = min(speed, 25) }
    if h.hasPrefix("motorway") || t["motorroad"] == "yes", !["yes", "designated"].contains(t["motorcycle"] ?? "") { flags |= RoadInfo.expressway }
    if ["destination", "customers", "delivery", "permit"].contains(rule) { flags |= RoadInfo.lastResort }
    let rough: Set<String> = ["unpaved", "gravel", "dirt", "ground", "earth", "mud", "sand", "compacted", "fine_gravel", "pebblestone", "rock", "grass"]
    if rough.contains(t["surface"] ?? "") || kind == .track && t["surface"] == nil { flags |= RoadInfo.unpaved; speed = max(8, speed * 6 / 10) }
    if ["bad", "very_bad", "horrible", "very_horrible"].contains(t["smoothness"] ?? "") { speed = max(8, speed * 7 / 10) }
    if ["impassable"].contains(t["smoothness"] ?? "") { return nil }
    var limit = 0; if let m = t["maxspeed"], let v = Int(m.prefix { $0.isNumber }) { limit = m.contains("mph") ? v * 8 / 5 : v }
    if limit >= 10 { speed = min(speed, limit) } else { limit = 0 }
    if t["route"] == "ferry" { kind = .ferry }
    let bits = RoadInfo(kind: kind, speed: speed, limit: limit).bits | flags
    let one = t["oneway:motorcycle"] ?? t["oneway"] ?? (flags & RoadInfo.roundabout != 0 || base == "motorway" ? "yes" : "no")
    switch one { case "yes", "1", "true": return (bits, 0); case "-1", "reverse": return (0, bits); case "reversible", "alternating": return nil; default: return (bits, bits) }
}

func place(_ t: [String: String]) -> (Place.Kind, Int)? {
    if let p = t["place"] {
        let people = Int(t["population"] ?? "") ?? 0, w = people > 0 ? Int(log10(Double(people))) : 0
        switch p { case "city": return (.city, 6 + w); case "town": return (.town, 3 + w); case "village": return (.village, w); case "hamlet", "isolated_dwelling": return (.village, 0); case "suburb", "neighbourhood", "quarter", "locality": return (.area, p == "suburb" ? 3 : 0); case "state", "country", "district", "county": return nil; default: return (.area, 0) }
    }
    if t["mountain_pass"] == "yes" || t["natural"] == "saddle" { return (.pass, 4) }
    switch t["amenity"] ?? "" {
    case "fuel": return (.fuel, 1); case "hospital": return (.hospital, 2); case "clinic", "doctors", "pharmacy": return (.hospital, 0)
    case "restaurant", "cafe", "fast_food", "food_court": return (.food, 0); case "atm", "bank": return (.cash, 0); case "bus_station": return (.station, 2)
    case "place_of_worship": return (.sight, 0); case "motorcycle_repair", "vehicle_inspection": return (.repair, 0)
    case "university", "college", "school", "police", "library", "townhall", "marketplace", "cinema", "theatre", "parking": return (.other, 0)
    default: break }
    switch t["tourism"] ?? "" { case "hotel", "guest_house", "hostel", "motel", "camp_site", "chalet", "alpine_hut", "apartment": return (.stay, 0); case "attraction", "viewpoint", "museum", "zoo", "theme_park", "gallery": return (.sight, 2); default: break }
    if ["motorcycle_repair", "motorcycle", "car_repair", "tyres"].contains(t["shop"] ?? "") { return (.repair, 1) }
    if ["station", "halt"].contains(t["railway"] ?? "") { return (.station, 3) }
    if t["aeroway"] == "aerodrome" { return (.station, 5) }
    if ["peak", "waterfall", "beach", "volcano", "hot_spring"].contains(t["natural"] ?? "") || t["waterway"] == "waterfall" || t["historic"] != nil { return (.sight, 1) }
    if t["natural"] == "water", t["name"] != nil { return (.sight, 1) }
    if t["shop"] != nil || t["office"] != nil || t["leisure"] != nil { return (.other, 0) }
    return nil
}

func spot(_ t: [String: String], _ lat: Int32, _ lon: Int32, _ node: Int64) -> Spot? {
    guard let (k, w) = place(t) else { return nil }
    let local = t["name"], en = t["name:en"]
    guard let n = en ?? local ?? t["brand"] ?? (k == .fuel ? "Fuel" : nil) else { return nil }
    let where_ = t["addr:suburb"] ?? t["addr:city"] ?? t["is_in:district"] ?? t["is_in"] ?? ""
    return Spot(lat: lat, lon: lon, kind: k, weight: w, name: n, extra: [local != n ? local : nil, t["alt_name"], t["old_name"], where_.isEmpty ? nil : where_].compactMap { $0 }.joined(separator: ", "), node: node)
}

// First reading: which roads, places drawn as outlines, and banned turns.
struct Ban { var from: Int64, via: Int64, to: Int64, only: Bool }
let placeKeys: Set<String> = ["place", "amenity", "tourism", "shop", "railway", "aeroway", "natural", "waterway", "historic", "office", "leisure", "mountain_pass"]
let firstPass = osm.each { b -> ([Way], [Spot], [Ban]) in
    var ways: [Way] = [], spots: [Spot] = [], bans: [Ban] = []
    b.items(3, { id, t, refs, _, _ in
        if refs.count > 1, let (f, r) = road(t) { ways.append(Way(id: id, refs: refs, fwd: f, back: r, label: (t["name:en"] ?? t["name"] ?? "") + "\u{0}" + (t["ref"]?.split(separator: ";").first.map(String.init) ?? ""))) }
        if let n = refs.first, let s = spot(t, 0, 0, n) { spots.append(s) }
    }, wants: placeKeys.union(["highway", "route"]))
    b.items(4, { _, t, ids, roles, types in
        guard let r = t["restriction:motorcycle"] ?? t["restriction"], r.hasPrefix("no_") || r.hasPrefix("only_"), !(t["except"] ?? "").contains("motorcycle") else { return }
        var f: Int64?, v: Int64?, to: Int64?
        for (i, id) in ids.enumerated() where i < roles.count && i < types.count { switch (b.text(Int(roles[i])), types[i]) { case ("from", 1): f = id; case ("via", 0): v = id; case ("to", 1): to = id; default: break } }
        if let f, let v, let to { bans.append(Ban(from: f, via: v, to: to, only: r.hasPrefix("only_"))) }
    }, wants: ["restriction", "restriction:motorcycle"])
    return (ways, spots, bans)
}
var ways = firstPass.flatMap(\.0), spots = firstPass.flatMap(\.1); let bans = firstPass.flatMap(\.2)
say("\(ways.count) roads, \(spots.count) outlined places, \(bans.count) banned turns")

// Points used by more than one road, or at a road's end, are junctions.
var refs: [Int64] = []; refs.reserveCapacity(ways.reduce(0) { $0 + $1.refs.count + 2 })
for w in ways { refs += w.refs; refs.append(w.refs.first!); refs.append(w.refs.last!) }
for s in spots { refs.append(s.node) }
refs.sort()
var ids: [Int64] = [], uses: [UInt8] = []
for r in refs { if r == ids.last { if uses[uses.count - 1] < 200 { uses[uses.count - 1] += 1 } } else { ids.append(r); uses.append(1) } }
refs = []
for s in spots { if let i = find(s.node), uses[i] > 0 { uses[i] -= 1 } } // places are not junctions
func find(_ id: Int64) -> Int? { var lo = 0, hi = ids.count; while lo < hi { let m = (lo + hi) / 2; if ids[m] < id { lo = m + 1 } else { hi = m } }; return lo < ids.count && ids[lo] == id ? lo : nil }
say("\(ids.count) points")

// Second reading: where those points are, and places marked as single points.
var lat = [Int32](repeating: .max, count: ids.count), lon = lat
let more = lat.withUnsafeMutableBufferPointer { la in lon.withUnsafeMutableBufferPointer { lo in
    nonisolated(unsafe) let la = la, lo = lo
    return osm.each { b -> [Spot] in
        var out: [Spot] = [], at = 0
        b.nodes { id, y, x, tags in
            guard x >= box[0], y >= box[1], x <= box[2], y <= box[3] else { return }
            if at >= ids.count || ids[at] > id || at + 64 < ids.count && ids[at + 64] < id { var l = 0, h = ids.count; while l < h { let m = (l + h) / 2; if ids[m] < id { l = m + 1 } else { h = m } }; at = l }
            while at < ids.count, ids[at] < id { at += 1 }
            if at < ids.count, ids[at] == id { la[at] = y; lo[at] = x }
            guard !tags.isEmpty else { return }
            var t: [String: String] = [:]; var i = tags.startIndex; while i + 1 < tags.endIndex { t[b.text(Int(tags[i]))] = b.text(Int(tags[i + 1])); i += 2 }
            if let s = spot(t, y, x, id) { out.append(s) }
        }
        return out
    }
} }
spots = spots.compactMap { s in guard let i = find(s.node), lat[i] != .max else { return nil }; var s = s; s.lat = lat[i]; s.lon = lon[i]; return s } + more.flatMap { $0 }
say("\(spots.count) places")

// Cut roads at junctions.
var shapes: [UInt8] = [], strings: [UInt8] = [0, 0], stringAt: [String: UInt32] = ["\u{0}": 0]
struct Edge { var from: Int, to: Int, shape: UInt32, length: UInt32, info: UInt32, name: UInt32, start: UInt8, end: UInt8, way: Int64 }
var edges: [Edge] = [], numberOf = [Int32](repeating: -1, count: ids.count)
func varint(_ v: UInt32, _ b: inout [UInt8]) { var v = v; while v > 127 { b.append(UInt8(v & 127 | 128)); v >>= 7 }; b.append(UInt8(v)) }
func zig(_ v: Int32) -> UInt32 { UInt32(bitPattern: v << 1 ^ v >> 31) }
func point(_ i: Int) -> Point { Point(Double(lat[i]) / 1e6, Double(lon[i]) / 1e6) }
func way8(_ a: Int, _ b: Int) -> UInt8 { UInt8(Int((bearing(point(a), point(b)) * 256 / 360).rounded()) & 255) }
/// Curvy roads are slower than their class suggests. Mountain roads would otherwise look far too fast.
func slowed(_ info: UInt32, _ bend: Double, _ length: Double) -> UInt32 { let s = Double(info & 255) / (1 + min(0.8, bend / max(length, 50))); return info & ~255 | UInt32(max(5, s.rounded())) }

for w in ways {
    // A road that leaves the box and comes back is cut, not joined with a false straight line.
    var runs: [[Int]] = [[]]
    for r in w.refs { if let i = find(r), lat[i] != .max { runs[runs.count - 1].append(i) } else if !runs.last!.isEmpty { runs.append([]) } }
    let label: UInt32
    if let s = stringAt[w.label] { label = s } else { let b = Array(w.label.utf8.prefix(400)); label = UInt32(strings.count); strings += [UInt8(b.count & 255), UInt8(b.count >> 8)] + b; stringAt[w.label] = label }
    for p in runs where p.count > 1 {
    var s = 0
    for i in 1..<p.count where uses[p[i]] > 1 || i == p.count - 1 {
        defer { s = i }
        var length = 0.0, bend = 0.0
        for j in (s + 1)...i { length += metres(point(p[j - 1]), point(p[j])); if j < i { let d = abs((bearing(point(p[j]), point(p[j + 1])) - bearing(point(p[j - 1]), point(p[j])) + 540).truncatingRemainder(dividingBy: 360) - 180); bend += d } }
        guard length > 0 else { continue }
        let at = UInt32(shapes.count); varint(UInt32(i - s - 1), &shapes)
        if i - s > 1 { for j in (s + 1)..<i { varint(zig(lat[p[j]] - lat[p[j - 1]]), &shapes); varint(zig(lon[p[j]] - lon[p[j - 1]]), &shapes) } }
        // Directions are taken a little way in, because the first metre of a mapped road is often crooked.
        func look(_ from: Int, _ step: Int, _ stop: Int) -> Int { var j = from + step, d = metres(point(p[from]), point(p[j])); while j != stop, d < 15 { d += metres(point(p[j]), point(p[j + step])); j += step }; return j }
        let a = way8(p[s], p[look(s, 1, i)]), b = way8(p[look(i, -1, s)], p[i]), n = UInt32((length * 10).rounded())
        if w.fwd != 0 { edges.append(Edge(from: p[s], to: p[i], shape: at, length: n, info: slowed(w.fwd, bend, length), name: label, start: a, end: b, way: w.id)) }
        if w.back != 0 { edges.append(Edge(from: p[i], to: p[s], shape: at | 1 << 31, length: n, info: slowed(w.back, bend, length), name: label, start: b &+ 128, end: a &+ 128, way: w.id)) }
    }
    }
}
ways = []; stringAt = [:]
say("\(edges.count) stretches, shapes \(shapes.count / 1_000_000) MB")

// Number the junctions so that neighbours on the ground are neighbours in the file: fewer pages to read on a phone.
var used = [Bool](repeating: false, count: ids.count); for e in edges { used[e.from] = true; used[e.to] = true }
func mix(_ x: UInt32) -> UInt64 { var v = UInt64(x); v = (v | v << 16) & 0x0000FFFF0000FFFF; v = (v | v << 8) & 0x00FF00FF00FF00FF; v = (v | v << 4) & 0x0F0F0F0F0F0F0F0F; v = (v | v << 2) & 0x3333333333333333; return (v | v << 1) & 0x5555555555555555 }
let order = ids.indices.filter { used[$0] }.map { (mix(UInt32(Int(lat[$0]) + 90_000_000)) << 1 | mix(UInt32(Int(lon[$0]) + 180_000_000)), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
for (i, n) in order.enumerated() { numberOf[n] = Int32(i) }
edges.sort { (numberOf[$0.from], $0.shape & 0x7FFF_FFFF) < (numberOf[$1.from], $1.shape & 0x7FFF_FFFF) }
var first = [UInt32](repeating: 0, count: order.count + 1); for e in edges { first[Int(numberOf[e.from]) + 1] += 1 }; for i in 1..<first.count { first[i] += first[i - 1] }

// Mark small networks that join nothing else.
var boss = Array(0..<Int32(order.count)), size = [Int32](repeating: 1, count: order.count)
func top(_ i: Int32) -> Int32 { var i = i; while boss[Int(i)] != i { boss[Int(i)] = boss[Int(boss[Int(i)])]; i = boss[Int(i)] }; return i }
for e in edges { let a = top(numberOf[e.from]), b = top(numberOf[e.to]); if a != b { boss[Int(a)] = b; size[Int(b)] += size[Int(a)] } }
var alone = 0; for i in edges.indices where size[Int(top(numberOf[edges[i].from]))] < 2000 { edges[i].info |= RoadInfo.island; alone += 1 }
say("\(alone) stretches on islands")

// Banned turns, as pairs of stretches.
var pairs: [UInt64] = [], byVia: [Int: [Int]] = [:]
let vias = Set(bans.compactMap { find($0.via) })
for (i, e) in edges.enumerated() where vias.contains(e.to) { byVia[e.to, default: []].append(i) }
for b in bans {
    guard let v = find(b.via), numberOf[v] >= 0 else { continue }
    let outs = Int(first[Int(numberOf[v])])..<Int(first[Int(numberOf[v]) + 1])
    guard outs.contains(where: { edges[$0].way == b.to }) else { continue }
    for a in byVia[v] ?? [] where edges[a].way == b.from { for x in outs where (edges[x].way == b.to) != b.only { pairs.append(UInt64(a) << 32 | UInt64(x)); edges[a].info |= RoadInfo.restricted } }
}
pairs = Array(Set(pairs)).sorted()

// Which stretches cross each square of about a kilometre.
var inCell: [UInt64] = [], seenShape = Set<UInt32>()
for (i, e) in edges.enumerated() where seenShape.insert(e.shape & 0x7FFF_FFFF).inserted {
    let start = e.shape >> 31 == 1 ? e.to : e.from, end = e.shape >> 31 == 1 ? e.from : e.to
    var at = Int(e.shape & 0x7FFF_FFFF), y = lat[start], x = lon[start], mine = Set<UInt32>()
    func next() -> Int32 { var v: UInt32 = 0, s: UInt32 = 0; while true { let c = shapes[at]; at += 1; v |= UInt32(c & 127) << s; if c < 128 { break }; s += 7 }; return Int32(bitPattern: v >> 1) ^ -Int32(v & 1) }
    var count: UInt32 = 0, s: UInt32 = 0; while true { let c = shapes[at]; at += 1; count |= UInt32(c & 127) << s; if c < 128 { break }; s += 7 }
    for k in 0...count {
        var ny = lat[end], nx = lon[end]; if k < count { ny = y + next(); nx = x + next() }
        let steps = max(1, Int(max(abs(ny - y), abs(nx - x))) / 2000)
        for q in 0...steps { let t = Double(q) / Double(steps); mine.insert(RoadFile.cell((Double(y) + t * Double(ny - y)) / 1e6, (Double(x) + t * Double(nx - x)) / 1e6)) }
        y = ny; x = nx
    }
    for c in mine { inCell.append(UInt64(c) << 32 | UInt64(i)) }
}
inCell.sort(); var cells: [UInt32] = [], cellStart: [UInt32] = []
for (i, c) in inCell.enumerated() where cells.last != UInt32(c >> 32) { cells.append(UInt32(c >> 32)); cellStart.append(UInt32(i)) }
cellStart.append(UInt32(inCell.count))
say("\(order.count) junctions, \(pairs.count) banned pairs, \(cells.count) squares")

// Places say which town they are near, because many share a name.
let towns = spots.filter { $0.kind == .city || $0.kind == .town }; var grid: [Int: [Int]] = [:]
for (i, t) in towns.enumerated() { grid[Int(t.lat / 500_000) * 1000 + Int(t.lon / 500_000), default: []].append(i) }
func town(_ s: Spot) -> String {
    var best = 60_000.0, name = ""
    for a in -1...1 { for b in -1...1 { for i in grid[(Int(s.lat / 500_000) + a) * 1000 + Int(s.lon / 500_000) + b] ?? [] where towns[i].name != s.name {
        let d = metres(Point(Double(s.lat) / 1e6, Double(s.lon) / 1e6), Point(Double(towns[i].lat) / 1e6, Double(towns[i].lon) / 1e6)); if d < best { best = d; name = towns[i].name } } } }
    return name
}
var records: [UInt32] = [], display: [UInt8] = [], fold: [UInt8] = []
for s in spots {
    let near = town(s)
    records += [UInt32(bitPattern: s.lat), UInt32(bitPattern: s.lon), UInt32(display.count), UInt32(fold.count), s.kind.rawValue | UInt32(s.weight) << 8]
    display += Array((s.name + "\u{0}" + near).utf8); fold += Array(RoadFile.folded(s.name + " " + s.extra + " " + near).utf8) + [0]
}

// Write.
var out = Data(RoadFile.magic); out.append(Data(count: RoadFile.sections * 16)); var index = 0
func put<T>(_ a: [T]) {
    while out.count % 8 != 0 { out.append(0) }
    let at = UInt64(out.count), n = UInt64(a.count * MemoryLayout<T>.stride); a.withUnsafeBytes { out.append(contentsOf: $0) }
    withUnsafeBytes(of: at) { out.replaceSubrange((8 + index * 16)..<(16 + index * 16), with: $0) }; withUnsafeBytes(of: n) { out.replaceSubrange((16 + index * 16)..<(24 + index * 16), with: $0) }; index += 1
}
put(order.flatMap { [lat[$0], lon[$0]] }); put(first); put(edges.map { UInt32(numberOf[$0.to]) }); put(edges.map(\.shape)); put(edges.map(\.length)); put(edges.map(\.info)); put(edges.map(\.name))
put(edges.flatMap { [$0.start, $0.end] }); put(shapes); put(strings); put(cells); put(cellStart); put(inCell.map { UInt32($0 & 0xFFFF_FFFF) }); put(pairs); put(records)
let cut = UInt32(4 + display.count); put([UInt8(cut & 255), UInt8(cut >> 8 & 255), UInt8(cut >> 16 & 255), UInt8(cut >> 24)] + display + fold)
try! out.write(to: URL(fileURLWithPath: args[2]))
say("wrote \(out.count / 1_000_000) MB")
