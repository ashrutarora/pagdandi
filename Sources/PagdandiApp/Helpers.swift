import AVFoundation
import Combine
import DashCore
import Foundation
import Roads
#if os(iOS)
import CallKit
import MediaPlayer
#endif

/// Speaks over music, then lets it come back up.
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    private let speaker = AVSpeechSynthesizer()
    var on = true
    override init() { super.init(); speaker.delegate = self }

    func say(_ s: String, _ t: Tongue) {
        guard on else { return }
        #if os(iOS)
        let a = AVAudioSession.sharedInstance()
        try? a.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers]); try? a.setActive(true)
        #endif
        let u = AVSpeechUtterance(string: s); u.voice = AVSpeechSynthesisVoice(language: t.rawValue); speaker.speak(u)
    }
    func hush() { speaker.stopSpeaking(at: .immediate) }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { rest() }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { rest() }
    private func rest() {
        #if os(iOS)
        if !speaker.isSpeaking { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        #endif
    }
}

struct Weather: Equatable {
    var degrees: Int, words: String, rain: Int, wind: Int, at: Point, time: Date

    /// Open-Meteo needs no account. The place is rounded to about a kilometre before it is sent.
    static func fetch(_ p: Point) async -> Weather? {
        let u = String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f&current=temperature_2m,weather_code,wind_speed_10m&hourly=precipitation_probability&forecast_hours=3&timezone=auto", p.lat, p.lon)
        struct Reply: Decodable { struct Now: Decodable { var temperature_2m: Double, weather_code: Int, wind_speed_10m: Double }; struct Hours: Decodable { var precipitation_probability: [Int?] }; var current: Now, hourly: Hours }
        guard let (d, _) = try? await URLSession.shared.data(from: URL(string: u)!), let r = try? JSONDecoder().decode(Reply.self, from: d) else { return nil }
        return Weather(degrees: Int(r.current.temperature_2m.rounded()), words: words(r.current.weather_code), rain: r.hourly.precipitation_probability.compactMap { $0 }.max() ?? 0, wind: Int(r.current.wind_speed_10m.rounded()), at: p, time: Date())
    }
    static func words(_ c: Int) -> String {
        switch c { case 0, 1: return "Clear"; case 2: return "Some cloud"; case 3: return "Cloudy"; case 45, 48: return "Fog"; case 51...57: return "Drizzle"; case 61...67, 80...82: return "Rain"; case 71...77, 85, 86: return "Snow"; case 95...99: return "Storm"; default: return "" }
    }
}

/// The song on the dash, from Spotify or Apple Music. iPhones do not let an app see what any other player is doing,
/// but Spotify has its own way in.
/// Used from the main thread only.
final class Music: ObservableObject {
    enum Source: String { case none, spotify, apple }
    typealias Song = SpotifyTalk.Song
    @Published private(set) var song: Song?
    private(set) var source = Source.none
    let spotify = Spotify()
    var on: Bool { source == .apple || source == .spotify && spotify.signedIn }
    #if os(iOS)
    private var player: MPMusicPlayerController { .systemMusicPlayer }
    private var watching = false
    #endif

    func use(_ s: Source, spotifyID: String) {
        if s != source { source = s; song = nil; spotify.end() }
        spotify.onSong = { [weak self] in if self?.source == .spotify { self?.song = $0 } }
        if s == .spotify { spotify.begin(spotifyID) }
        #if os(iOS)
        guard s == .apple else { return }
        MPMediaLibrary.requestAuthorization { a in DispatchQueue.main.async {
            guard a == .authorized, !self.watching else { self.read(); return }
            self.watching = true; self.player.beginGeneratingPlaybackNotifications(); self.read()
            for n in [Notification.Name.MPMusicPlayerControllerNowPlayingItemDidChange, .MPMusicPlayerControllerPlaybackStateDidChange] { NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.read() } }
        } }
        #endif
    }
    private func read() {
        #if os(iOS)
        if source == .apple, watching { song = player.nowPlayingItem.map { Song(title: $0.title ?? "", album: $0.albumTitle ?? "", artist: $0.artist ?? "", playing: player.playbackState == .playing) } }
        #endif
    }
    func next() {
        if source == .spotify { spotify.next(); return }
        #if os(iOS)
        player.skipToNextItem()
        #endif
    }
    func previous() {
        if source == .spotify { spotify.previous(); return }
        #if os(iOS)
        player.skipToPreviousItem()
        #endif
    }
    func playPause() {
        if source == .spotify { spotify.playPause(); return }
        #if os(iOS)
        if player.playbackState == .playing { player.pause() } else { player.play() }
        #endif
    }
}

/// Closures and jams from TomTom, with the rider's own free key.
enum Traffic {
    static func fetch(_ t: Track, from: Double, to: Double, key: String) async -> [Incident]? {
        let boxes = Incident.boxes(t, from: from, to: to).prefix(6)
        return await withTaskGroup(of: [Incident]?.self) { g in
            for b in boxes { g.addTask { await one(b, key) } }
            var all: [String: Incident] = [:], ok = false
            for await r in g { if let r { ok = true; for i in r { all[i.id] = i } } }
            return ok ? Array(all.values) : nil
        }
    }
    private static func one(_ b: (w: Double, s: Double, e: Double, n: Double), _ key: String) async -> [Incident]? {
        var c = URLComponents(string: "https://api.tomtom.com/traffic/services/5/incidentDetails")!
        c.queryItems = [.init(name: "key", value: key), .init(name: "bbox", value: String(format: "%.4f,%.4f,%.4f,%.4f", b.w, b.s, b.e, b.n)), .init(name: "language", value: "en-GB"), .init(name: "timeValidityFilter", value: "present"),
                        .init(name: "fields", value: "{incidents{type,geometry{type,coordinates},properties{id,iconCategory,delay,events{description}}}}")]
        var r = URLRequest(url: c.url!); r.timeoutInterval = 8
        guard let (d, a) = try? await URLSession.shared.data(for: r), (a as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Incident.read(d)
    }
}

/// Tells the dash that the phone is ringing. An iPhone never tells apps who is calling.
final class Calls: NSObject {
    var onChange: (String?) -> Void = { _ in }
    #if os(iOS)
    private let watcher = CXCallObserver()
    override init() { super.init(); watcher.setDelegate(self, queue: .main) }
    #endif
}
#if os(iOS)
extension Calls: CXCallObserverDelegate {
    func callObserver(_ o: CXCallObserver, callChanged c: CXCall) { onChange(o.calls.contains { !$0.hasEnded && !$0.hasConnected && !$0.isOutgoing } ? "Incoming call" : nil) }
}
#endif

/// What the app remembers, as small JSON files in its own folder.
struct Store {
    static let folder: URL = { let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]; return ProcessInfo.processInfo.environment["PAGDANDI_HOME"].map { URL(fileURLWithPath: $0) } ?? u }()
    static func sub(_ n: String) -> URL { let u = folder.appendingPathComponent(n, isDirectory: true); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    static func load<T: Decodable>(_ n: String, _ t: T.Type) -> T? { (try? Data(contentsOf: folder.appendingPathComponent(n))).flatMap { try? JSONDecoder().decode(t, from: $0) } }
    static func save<T: Encodable>(_ n: String, _ v: T) { try? JSONEncoder().encode(v).write(to: folder.appendingPathComponent(n), options: .atomic) }
}

struct SavedPlace: Codable, Hashable, Identifiable { var name: String, detail: String, lat: Double, lon: Double; var id: String { "\(name)|\(lat)|\(lon)" }; var at: Point { Point(lat, lon) } }

struct Settings: Codable, Equatable {
    var wifi = "", tongue = "en-IN", voice = true, light = "auto", expressways = false, avoidUnpaved = false, avoidFerries = false, weather = true, music = "none", spotifyID = "", traffic = true, speed = true
    var options: RideOptions { var o = RideOptions(); o.expressways = expressways; o.avoidUnpaved = avoidUnpaved; o.avoidFerries = avoidFerries; return o }
}

/// A finished or running ride.
struct RideLog: Codable, Identifiable {
    struct Spot: Codable { var lat: Double, lon: Double, height: Double, time: Double }
    var id = UUID(), started = Date(), spots: [Spot] = [], metres = 0.0, moving = 0.0, top = 0.0
    mutating func add(_ f: Guide.Fix, _ height: Double) {
        guard f.accuracy < 50 else { return }
        if let l = spots.last { let d = DashCore.metres(Point(l.lat, l.lon), f.at), t = f.time - l.time; guard d >= 8, t > 0 else { return }; if t < 60 { metres += d; moving += t }; top = max(top, f.speed) }
        spots.append(Spot(lat: f.at.lat, lon: f.at.lon, height: height, time: f.time))
    }
    var gpx: String {
        let iso = ISO8601DateFormatter()
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"Pagdandi\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><name>\(iso.string(from: started))</name><trkseg>\n" + spots.map { "<trkpt lat=\"\($0.lat)\" lon=\"\($0.lon)\"><ele>\(Int($0.height))</ele><time>\(iso.string(from: Date(timeIntervalSince1970: $0.time)))</time></trkpt>" }.joined(separator: "\n") + "\n</trkseg></trk></gpx>\n"
    }
}
