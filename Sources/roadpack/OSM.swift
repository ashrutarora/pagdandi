import Bytework
import Foundation

/// Reads OpenStreetMap's .osm.pbf files, block by block and on all processor cores.
struct OSMFile {
    let data: Data, blocks: [Range<Int>]

    init?(_ path: String) {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) else { return nil }
        var at = 0, found: [Range<Int>] = []
        while at + 4 <= d.count {
            let n = Int(d[at]) << 24 | Int(d[at + 1]) << 16 | Int(d[at + 2]) << 8 | Int(d[at + 3]); at += 4
            guard n > 0, at + n <= d.count else { return nil }
            var r = Reader(d.subdata(in: at..<(at + n))), kind = "", size = 0; at += n
            while r.more, let t = r.varint() { if t == 10, let x = r.range() { kind = String(decoding: r.b[x], as: UTF8.self) } else if t == 24 { size = Int(r.varint() ?? 0) } else if !r.skip(t & 7) { return nil } }
            guard size > 0, at + size <= d.count else { return nil }
            if kind == "OSMData" { found.append(at..<(at + size)) }
            at += size
        }
        data = d; blocks = found
    }

    /// Runs `work` for every block and returns the results in file order.
    func each<T>(_ work: @escaping (Block) -> T) -> [T] {
        var out = [T?](repeating: nil, count: blocks.count); let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: blocks.count) { i in
            autoreleasepool { if let b = Block(data.subdata(in: blocks[i])) { let r = work(b); lock.lock(); out[i] = r; lock.unlock() } }
        }
        return out.compactMap { $0 }
    }
}

struct Block {
    let b: [UInt8]; var strings: [Range<Int>] = [], groups: [Range<Int>] = [], grain: Int64 = 100, lat0: Int64 = 0, lon0: Int64 = 0

    init?(_ blob: Data) {
        var r = Reader(blob), body: Data?
        while r.more, let t = r.varint() { if t == 26, let x = r.range() { body = gunzip(Data(r.b[x])) } else if t == 10, let x = r.range() { body = Data(r.b[x]) } else if !r.skip(t & 7) { return nil } }
        guard let body else { return nil }
        var q = Reader(body); b = q.b
        while q.more, let t = q.varint() {
            switch t {
            case 10: guard let x = q.range() else { return nil }; var s = Reader(b, x); while s.more, let k = s.varint() { if k == 10, let y = s.range() { strings.append(y) } else if !s.skip(k & 7) { return nil } }
            case 18: guard let x = q.range() else { return nil }; groups.append(x)
            case 136: grain = Int64(q.varint() ?? 100)
            case 152: lat0 = Int64(bitPattern: q.varint() ?? 0)
            case 160: lon0 = Int64(bitPattern: q.varint() ?? 0)
            default: if !q.skip(t & 7) { return nil }
            }
        }
    }

    func text(_ i: Int) -> String { i < strings.count ? String(decoding: b[strings[i]], as: UTF8.self) : "" }
    static func zig(_ v: UInt64) -> Int64 { Int64(bitPattern: v >> 1) ^ -Int64(v & 1) }
    func list(_ r: Range<Int>, delta: Bool) -> [Int64] { var q = Reader(b, r), out: [Int64] = [], sum: Int64 = 0; while q.more, let v = q.varint() { if delta { sum &+= Self.zig(v); out.append(sum) } else { out.append(Int64(bitPattern: v)) } }; return out }

    /// Calls back with id, latitude and longitude in millionths of a degree, and tags as string numbers.
    func nodes(_ visit: (Int64, Int32, Int32, ArraySlice<Int64>) -> Void) {
        for g in groups {
            var r = Reader(b, g)
            while r.more, let t = r.varint() {
                guard t == 18, let x = r.range() else { if !r.skip(t & 7) { return }; continue }
                var d = Reader(b, x), ids: [Int64] = [], lats: [Int64] = [], lons: [Int64] = [], tags: [Int64] = []
                while d.more, let k = d.varint() {
                    switch k {
                    case 10: if let y = d.range() { ids = list(y, delta: true) }
                    case 66: if let y = d.range() { lats = list(y, delta: true) }
                    case 74: if let y = d.range() { lons = list(y, delta: true) }
                    case 82: if let y = d.range() { tags = list(y, delta: false) }
                    default: if !d.skip(k & 7) { return }
                    }
                }
                guard ids.count == lats.count, ids.count == lons.count else { continue }
                var at = 0
                for i in ids.indices {
                    let s = at; while at < tags.count, tags[at] != 0 { at += 2 }
                    visit(ids[i], Int32((lat0 + grain * lats[i]) / 1000), Int32((lon0 + grain * lons[i]) / 1000), tags.isEmpty ? [] : tags[s..<min(at, tags.count)]); at += 1
                }
            }
        }
    }

    /// Ways (field 3) or relations (field 4): id, tags, then references, roles and member types.
    func items(_ field: UInt64, _ visit: (Int64, [String: String], [Int64], [Int64], [Int64]) -> Void, wants: Set<String>) {
        for g in groups {
            var r = Reader(b, g)
            while r.more, let t = r.varint() {
                guard t == field << 3 | 2, let x = r.range() else { if !r.skip(t & 7) { return }; continue }
                var w = Reader(b, x), id: Int64 = 0, keys: Range<Int>?, vals: Range<Int>?, a: Range<Int>?, c: Range<Int>?, m: Range<Int>?
                while w.more, let k = w.varint() {
                    switch k {
                    case 8: id = Int64(bitPattern: w.varint() ?? 0)
                    case 18: keys = w.range()
                    case 26: vals = w.range()
                    case 66: a = w.range()
                    case 74: c = w.range()
                    case 82: m = w.range()
                    default: if !w.skip(k & 7) { return }
                    }
                }
                guard let keys, let vals else { continue }
                let ks = list(keys, delta: false), vs = list(vals, delta: false); var tags: [String: String] = [:], wanted = false
                for (i, k) in ks.enumerated() where i < vs.count { let key = text(Int(k)); tags[key] = text(Int(vs[i])); if wants.contains(key) { wanted = true } }
                guard wanted else { continue }
                if field == 3 { visit(id, tags, a.map { list($0, delta: true) } ?? [], [], []) }
                else { visit(id, tags, c.map { list($0, delta: true) } ?? [], a.map { list($0, delta: false) } ?? [], m.map { list($0, delta: false) } ?? []) }
            }
        }
    }
}
