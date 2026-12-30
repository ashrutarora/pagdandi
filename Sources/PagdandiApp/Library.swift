import Combine
import Compression
import DashCore
import DashMap
import Foundation
import Roads

/// A region that can be downloaded: its map, and its roads and places.
struct Pack: Codable, Identifiable, Equatable {
    struct File: Codable, Equatable { var name: String, url: URL, bytes: Int, unpacked: Int }
    var id: String, name: String, detail: String, updated: String, files: [File]
    var bytes: Int { files.reduce(0) { $0 + $1.bytes } }
    var unpacked: Int { files.reduce(0) { $0 + $1.unpacked } }
}

/// Maps kept on the phone, and downloads that carry on when the app is closed.
package final class Library: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published private(set) var maps: [MapFile] = []
    @Published private(set) var packs = Store.load("packs.json", [Pack].self) ?? []
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var problem: String?
    @Published private(set) var looking = false
    private var roadFiles: [RoadFile] = []
    static var wake: (() -> Void)?
    static let list = URL(string: "https://raw.githubusercontent.com/ashrutarora/pagdandi/main/maps.json")!
    private let folder = Store.sub("Maps")
    private lazy var web: URLSession = {
        #if os(iOS)
        let c = URLSessionConfiguration.background(withIdentifier: "pagdandi.maps"); c.sessionSendsLaunchEvents = true
        #else
        let c = URLSessionConfiguration.default
        #endif
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    package override init() { super.init(); var f = folder, v = URLResourceValues(); v.isExcludedFromBackup = true; try? f.setResourceValues(v); open(); resume() }

    var hasMaps: Bool { !maps.isEmpty && !roadFiles.isEmpty }

    func open() {
        let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        // The smaller region first: it is quicker to read, and the big one is there when a ride leaves it.
        func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        roadFiles = all.filter { $0.pathExtension == "roads" }.sorted { size($0) < size($1) }.compactMap(RoadFile.init); maps = all.filter { $0.pathExtension == "pmtiles" }.compactMap(MapFile.init)
    }

    func roads(_ a: Point, _ b: Point) -> RoadFile? { roadFiles.first { $0.covers(a) && $0.covers(b) } }
    func search(_ s: String, near p: Point?) -> [Place] {
        var seen = Set<String>(); return roadFiles.flatMap { $0.search(s, near: p, limit: 25) }.filter { seen.insert("\($0.name)\(Int($0.at.lat * 500))\(Int($0.at.lon * 500))").inserted }
    }
    func nearest(_ k: Place.Kind, _ p: Point) -> [Place] { roadFiles.first { $0.covers(p) }?.nearest(k, to: p, limit: 25) ?? [] }

    func has(_ p: Pack) -> Bool { p.files.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.name).path) } }

    func look() {
        looking = true; problem = nil
        var r = URLRequest(url: Self.list); r.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: r) { d, _, _ in
            let p = d.flatMap { try? JSONDecoder().decode([Pack].self, from: $0) }
            DispatchQueue.main.async { self.looking = false; if let p { self.packs = p; Store.save("packs.json", p) } else if self.packs.isEmpty { self.problem = "Could not reach the list of maps. Check your internet and try again." } }
        }.resume()
    }

    func get(_ p: Pack) {
        let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
        guard free > Int64(p.unpacked + p.bytes / 2) else { problem = "Not enough space. \(p.name) needs \(Self.size(p.unpacked + p.bytes / 2)) free while it unpacks."; return }
        problem = nil; progress[p.id] = 0
        for f in p.files where !FileManager.default.fileExists(atPath: folder.appendingPathComponent(f.name).path) { let t = web.downloadTask(with: f.url); t.taskDescription = "\(p.id)|\(f.name)|\(f.unpacked)"; t.countOfBytesClientExpectsToReceive = Int64(f.bytes); t.resume() }
    }
    func cancel(_ p: Pack) { web.getAllTasks { for t in $0 where t.taskDescription?.hasPrefix(p.id + "|") == true { t.cancel() } }; progress[p.id] = nil }
    func remove(_ p: Pack) { let kept = Set(packs.filter { $0.id != p.id && has($0) }.flatMap { $0.files.map(\.name) }); for f in p.files where !kept.contains(f.name) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f.name)) }; open() }
    private func resume() { web.getAllTasks { t in DispatchQueue.main.async { for x in t { if let id = x.taskDescription?.split(separator: "|").first { self.progress[String(id)] = 0 } } } } }
    static func size(_ b: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file) }

    package func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = t.taskDescription?.split(separator: "|").first.map(String.init) else { return }
        s.getAllTasks { all in
            let mine = all.filter { $0.taskDescription?.hasPrefix(id + "|") == true }, got = mine.reduce(Int64(0)) { $0 + $1.countOfBytesReceived }
            DispatchQueue.main.async { guard self.progress[id] != nil, let p = self.packs.first(where: { $0.id == id }) else { return }
                let waiting = Set(mine.compactMap { $0.taskDescription?.split(separator: "|").dropFirst().first.map(String.init) }), done = p.files.filter { !waiting.contains($0.name) }.reduce(0) { $0 + $1.bytes }
                self.progress[id] = min(1, Double(Int(got) + done) / Double(max(1, p.bytes))) }
        }
    }

    package func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo at: URL) {
        guard let d = t.taskDescription?.split(separator: "|").map(String.init), d.count == 3, let size = Int(d[2]) else { return }
        let to = folder.appendingPathComponent(d[1]), ok = (t.response as? HTTPURLResponse)?.statusCode == 200 && Self.place(at, to, size, packed: t.originalRequest?.url?.pathExtension == "lzfse")
        DispatchQueue.main.async { if !ok { self.problem = "\(d[1]) did not arrive whole. Try again."; self.progress[d[0]] = nil }; self.open(); if let p = self.packs.first(where: { $0.id == d[0] }), self.has(p) { self.progress[d[0]] = nil } }
    }
    package func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        guard let e, (e as? URLError)?.code != .cancelled, let id = t.taskDescription?.split(separator: "|").first.map(String.init) else { return }
        DispatchQueue.main.async { self.progress[id] = nil; self.problem = "The download stopped: \(e.localizedDescription)" }
    }
    package func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) { DispatchQueue.main.async { Self.wake?(); Self.wake = nil } }

    /// Unpacks piece by piece into a side file and moves it into place only when the size is right.
    package static func place(_ from: URL, _ to: URL, _ size: Int, packed: Bool) -> Bool {
        let side = to.appendingPathExtension("part"), fm = FileManager.default; try? fm.removeItem(at: side)
        if packed {
            guard fm.createFile(atPath: side.path, contents: nil), let i = try? FileHandle(forReadingFrom: from), let o = try? FileHandle(forWritingTo: side) else { return false }
            defer { try? i.close(); try? o.close() }
            do {
                let f = try InputFilter(.decompress, using: .lzfse) { (n: Int) -> Data? in try i.read(upToCount: n) }
                while let d = try autoreleasepool(invoking: { try f.readData(ofLength: 1 << 20) }), !d.isEmpty { try o.write(contentsOf: d) }
            } catch { try? fm.removeItem(at: side); return false }
        } else { guard (try? fm.moveItem(at: from, to: side)) != nil else { return false } }
        guard (try? fm.attributesOfItem(atPath: side.path)[.size] as? Int) == size else { try? fm.removeItem(at: side); return false }
        try? fm.removeItem(at: to); return (try? fm.moveItem(at: side, to: to)) != nil
    }

    // MARK: Rides and tracks

    static func rides() -> [RideLog] { ((try? FileManager.default.contentsOfDirectory(at: Store.sub("Rides"), includingPropertiesForKeys: nil)) ?? []).compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(RideLog.self, from: $0) } }.sorted { $0.started > $1.started } }
    static func delete(_ r: RideLog) { try? FileManager.default.removeItem(at: Store.sub("Rides").appendingPathComponent("\(r.id).json")) }
}
