import Combine
import CoreLocation
import DashCore
import DashLink
import DashMap
import Foundation
import ImageIO
import Roads

struct Choice: Identifiable { var id: String { title }; var title: String, route: Route; /// nil when there was no live traffic.
    var delay: Double?, closed = 0 }

/// The heart of the app: takes in locations and joystick presses, and decides what to show and say.
final class Ride: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum View: Int, CaseIterable { case map, trip, fuel, weather, music, photo }

    @Published private(set) var here: Guide.Fix?
    @Published private(set) var height = 0.0
    @Published private(set) var status = DashSession.Status.off
    @Published private(set) var now: Guide.Update?
    @Published private(set) var stops: [SavedPlace] = []
    @Published private(set) var choices: [Choice] = []
    @Published private(set) var planning = false
    @Published var trafficKey = Secret.get("tomtom") ?? "" { didSet { Secret.set("tomtom", trafficKey.trimmingCharacters(in: .whitespaces)) } }
    @Published var problem: String?
    @Published private(set) var riding = false
    @Published private(set) var demo = false
    @Published private(set) var log: RideLog?
    @Published private(set) var weather: Weather?
    @Published private(set) var view = View.map
    @Published var settings = Store.load("settings.json", Settings.self) ?? Settings() { didSet { if settings != oldValue { Store.save("settings.json", settings); apply() } } }
    @Published private(set) var recent = Store.load("recent.json", [SavedPlace].self) ?? []
    @Published private(set) var saved = Store.load("saved.json", [SavedPlace].self) ?? []
    @Published private(set) var denied = false
    @Published private(set) var photo = Ride.loadPhoto()

    let screen = DashScreen(), music = Music(), library = Library()
    private let gps = CLLocationManager(), voice = Voice(), calls = Calls(), session = DashSession(), work = DispatchQueue(label: "routes", qos: .userInitiated)
    private(set) var route: Route?
    private var guide: Guide?, zoom = 1.0, fuel: [Place] = [], chosen = 0, whole: Date?, rerouting = false, asked = Date.distantPast, plan = 0, bag = Set<AnyCancellable>(), demoTimer: Timer?, demoAt = 0.0, viewSince = Date(), incidents: [Incident] = [], checked = Date.distantPast, handled = Set<String>()

    override init() {
        super.init()
        gps.delegate = self; gps.desiredAccuracy = kCLLocationAccuracyBestForNavigation; gps.distanceFilter = kCLDistanceFilterNone
        session.draw = { [screen] g in screen.draw(g) }
        session.onStatus = { [weak self] s in DispatchQueue.main.async { self?.status = s } }
        session.onStick = { [weak self] s in DispatchQueue.main.async { self?.stick(s) } }
        calls.onChange = { [weak self] c in self?.session.show(caller: c) }
        library.$maps.sink { [screen] m in screen.set(m) }.store(in: &bag)
        music.$song.sink { [weak self] s in self?.session.show(song: s.map { ($0.title, $0.album, $0.artist) }); DispatchQueue.main.async { self?.refresh() } }.store(in: &bag)
        apply(); rehearse()
    }

    /// For checks and screenshots: PAGDANDI_AT=lat,lon puts you there, PAGDANDI_TO plans a route, PAGDANDI_RIDE=metres rides it.
    private func rehearse() {
        let e = ProcessInfo.processInfo.environment
        func point(_ k: String) -> Point? { (e[k]?.split(separator: ",").compactMap { Double($0) }).flatMap { $0.count == 2 ? Point($0[0], $0[1]) : nil } }
        guard let at = point("PAGDANDI_AT") else { return }
        demo = true; height = 920; here = .init(at: at, speed: 0, course: nil, accuracy: 5, time: Date().timeIntervalSince1970); refresh()
        guard let to = point("PAGDANDI_TO") else { return }
        go(to: SavedPlace(name: e["PAGDANDI_NAME"] ?? "Destination", detail: "", lat: to.lat, lon: to.lon))
        guard let d = e["PAGDANDI_RIDE"].flatMap(Double.init) else { return }
        $choices.filter { !$0.isEmpty }.first().sink { [weak self] c in DispatchQueue.main.async { self?.startDemo(c[0].route); self?.demoAt = d; self?.demoStep(); if let v = e["PAGDANDI_VIEW"].flatMap(Int.init) { for _ in 0..<v { self?.stick(.down) } } } }.store(in: &bag)
    }

    private func apply() { voice.on = settings.voice; guide?.tongue = tongue; music.use(Music.Source(rawValue: settings.music) ?? .none, spotifyID: settings.spotifyID.trimmingCharacters(in: .whitespaces)); refresh() }
    private var tongue: Tongue { Tongue(rawValue: settings.tongue) ?? .english }

    // MARK: Location

    func locate() { gps.requestWhenInUseAuthorization(); gps.startUpdatingLocation() }

    /// Keeps going with the phone locked. iOS shows its blue location sign the whole time.
    private func background(_ on: Bool) {
        #if os(iOS)
        gps.allowsBackgroundLocationUpdates = on; gps.showsBackgroundLocationIndicator = on; gps.pausesLocationUpdatesAutomatically = !on; gps.activityType = .automotiveNavigation
        #endif
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) { denied = [.denied, .restricted].contains(m.authorizationStatus); if !denied, m.authorizationStatus != .notDetermined { m.startUpdatingLocation() } }
    func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {}
    func locationManager(_ m: CLLocationManager, didUpdateLocations all: [CLLocation]) {
        guard !demo else { return }
        for l in all where l.horizontalAccuracy >= 0 {
            height = l.verticalAccuracy > 0 ? l.altitude : height
            moved(.init(at: Point(l.coordinate.latitude, l.coordinate.longitude), speed: max(0, l.speed), course: l.course >= 0 && l.speed > 1 ? l.course : nil, accuracy: l.horizontalAccuracy, time: l.timestamp.timeIntervalSince1970))
        }
    }

    func moved(_ f: Guide.Fix) {
        var f = f; if f.course == nil { f.course = here?.course }
        here = f; log?.add(f, height)
        if let g = guide {
            let d = Calendar.current.dateComponents([.hour, .minute], from: Date()), u = g.update(f, minute: d.hour! * 60 + d.minute!)
            now = u; for s in u.say { voice.say(s, tongue) }
            session.show(card: u.card)
            if u.needsRoute, !g.route.fixed { reroute(f) } else { watchTraffic(f) }
        }
        if settings.weather, !demo, status == .showing || riding { freshWeather(f.at) }
        refresh()
    }

    private func freshWeather(_ p: Point) {
        guard Date().timeIntervalSince(asked) > 60, weather.map({ Date().timeIntervalSince($0.time) > 1200 || metres($0.at, p) > 15_000 }) ?? true else { return }
        asked = Date()
        Task { @MainActor in if let w = await Weather.fetch(p) { self.weather = w; self.refresh() } }
    }

    // MARK: Planning

    func go(to p: SavedPlace) { stops = [p]; remember(p); planRoutes() }
    func add(stop p: SavedPlace) { stops.insert(p, at: max(0, stops.count - 1)); remember(p); planRoutes() }
    func remove(stop p: SavedPlace) { stops.removeAll { $0 == p }; if stops.isEmpty { clear() } else { planRoutes() } }
    func clear() { plan += 1; planning = false; stops = []; choices = [] }
    func toggleSaved(_ p: SavedPlace) { if let i = saved.firstIndex(of: p) { saved.remove(at: i) } else { saved.insert(p, at: 0) }; Store.save("saved.json", saved) }
    private func remember(_ p: SavedPlace) { recent.removeAll { $0 == p }; recent.insert(p, at: 0); recent = Array(recent.prefix(20)); Store.save("recent.json", recent) }

    private func planRoutes() {
        guard let from = here?.at else { problem = "Waiting for your location. Try again in a moment."; return }
        guard let f = library.roads(from, stops.last!.at) else { problem = "Download a map that covers this ride first."; return }
        plan += 1; let mine = plan, to = stops.map(\.at), base = settings.options, key = liveKey; planning = true; choices = []; problem = nil
        func routes(_ live: Conditions) -> ([Choice], Error?) {
            var out: [Choice] = [], why: Error?
            for (title, quiet) in [("Fastest", false), ("Quieter roads", true)] {
                var o = base; o.quietRoads = quiet
                do { let r = try Router(f, live: live).route(from, through: to, options: o); if out.allSatisfy({ abs($0.route.metres - r.metres) > 300 }) { out.append(Choice(title: title, route: r)) } } catch { why = error }
            }
            return (out, why)
        }
        work.async {
            let (first, why) = routes(Conditions())
            func finish(_ c: [Choice], _ i: [Incident]) { DispatchQueue.main.async { guard mine == self.plan else { return }; self.planning = false; self.incidents = i; self.choices = c; if c.isEmpty { self.problem = Self.words(why) } } }
            guard let key, let t = first.first?.route.track else { finish(first, []); return }
            // Look at the traffic along the first answer, then plan again knowing it.
            Task {
                guard let seen = await Traffic.fetch(t, from: 0, to: 360_000, key: key) else { finish(first, []); return }
                self.work.async {
                    var again = routes(Conditions(seen, on: f)).0
                    if again.isEmpty { again = first } // every way is closed: show the road, and say so
                    finish(again.map { c in var c = c; let hits = seen.filter { c.route.meets($0, after: 0) != nil }; c.delay = hits.reduce(0) { $0 + $1.delay }; c.closed = hits.filter(\.closed).count; return c }, seen)
                }
            }
        }
    }
    private var liveKey: String? { let k = trafficKey.trimmingCharacters(in: .whitespaces); return settings.traffic && !k.isEmpty && !demo ? k : nil }

    /// Every five minutes on a ride, looks 60 km ahead. A closure, or five minutes of new delay, means planning again.
    private func watchTraffic(_ f: Guide.Fix) {
        guard let key = liveKey, let r = route, !r.fixed, let u = now, !rerouting, Date().timeIntervalSince(checked) > 300 else { return }
        checked = Date(); let mine = plan
        Task { @MainActor in
            guard let seen = await Traffic.fetch(r.track, from: u.done, to: u.done + 60_000, key: key), mine == self.plan, self.riding, self.route?.metres == r.metres, let at = self.here else { return }
            self.incidents = seen
            let new = seen.filter { !self.handled.contains($0.id) && r.meets($0, after: (self.now?.done ?? u.done) + 100) != nil }
            guard new.contains(where: \.closed) || new.reduce(0, { $0 + $1.delay }) >= 300 else { return }
            self.handled.formUnion(new.map(\.id)); self.reroute(at, why: new.contains(where: \.closed) ? self.tongue.closedAhead : self.tongue.slowAhead)
        }
    }

    static func words(_ e: Error?) -> String {
        switch e as? Router.Failure { case .startFarFromRoad: return "You are more than 3 km from any road on this map."; case .endFarFromRoad: return "That place is more than 3 km from any road on this map."; default: return "No way there by motorcycle on this map." }
    }

    private func reroute(_ f: Guide.Fix, why: String? = nil) {
        guard !rerouting, let r = route, let u = now, let file = library.roads(f.at, r.track.points.last!) else { return }
        rerouting = true; voice.say(why ?? tongue.rerouting, tongue)
        let to = r.stops.filter { $0 > u.done + 50 }.map { r.track.at($0) }, o = settings.options, mine = plan, seen = incidents
        work.async {
            func go(_ c: Conditions) -> Route? { try? Router(file, live: c).route(f.at, through: to, heading: f.speed > 2 ? f.course : nil, options: o) }
            let n = go(Conditions(seen, on: file)) ?? go(Conditions())
            DispatchQueue.main.async { self.rerouting = false; if let n, self.riding, mine == self.plan { self.route = n; self.guide = Guide(n, tongue: self.tongue); self.refresh() } }
        }
    }

    // MARK: Riding

    func start(_ r: Route?) {
        plan += 1; route = r; guide = r.map { Guide($0, tongue: tongue) }; now = nil; choices = []; riding = true; view = .map; zoom = 1; log = log ?? RideLog(); handled = Set(incidents.map(\.id)); checked = Date()
        locate(); background(true); if !settings.wifi.isEmpty, !demo, status == .off { connect() }
        if let h = here { moved(h) }
    }

    func follow(_ t: Track, name: String) { stops = [SavedPlace(name: name, detail: "", lat: t.points.last!.lat, lon: t.points.last!.lon)]; start(Route(following: t)) }

    func finish() {
        demoTimer?.invalidate(); demoTimer = nil
        if let l = log, l.metres > 200, !demo { let u = Store.sub("Rides").appendingPathComponent("\(l.id).json"); try? JSONEncoder().encode(l).write(to: u, options: .atomic) }
        demo = false; log = nil; route = nil; guide = nil; now = nil; riding = false; stops = []; voice.hush(); session.show(card: Card(title: "Pagdandi"))
        if status == .off { background(false) }; refresh()
    }

    /// Rides the route by itself, to see how everything looks and sounds without leaving home.
    func startDemo(_ r: Route) {
        demo = true; demoAt = 0; start(r); height = 900
        demoTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.demoStep() }
    }
    func demoStep() {
        guard let r = route, demo else { return }
        demoAt = min(r.metres, demoAt + 14); let p = r.track.at(demoAt), q = r.track.at(min(r.metres, demoAt + 10))
        moved(.init(at: p, speed: demoAt < r.metres ? 14 : 0, course: demoAt < r.metres ? bearing(p, q) : nil, accuracy: 5, time: Date().timeIntervalSince1970))
    }

    // MARK: Dash

    private static let photoFile = Store.folder.appendingPathComponent("photo.jpg")
    private static func loadPhoto() -> CGImage? { (try? Data(contentsOf: photoFile)).flatMap(small) }
    /// Photos are far larger than the dash, so only a small copy is kept.
    private static func small(_ d: Data) -> CGImage? {
        CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1100] as CFDictionary) }
    }
    func set(photo d: Data?) {
        photo = d.flatMap(Self.small); try? FileManager.default.removeItem(at: Self.photoFile); if view == .photo { view = .map }; refresh()
        if let p = photo, let o = CGImageDestinationCreateWithURL(Self.photoFile as CFURL, "public.jpeg" as CFString, 1, nil) { CGImageDestinationAddImage(o, p, nil); CGImageDestinationFinalize(o) }
    }

    func connect() { guard !settings.wifi.isEmpty else { return }; locate(); background(true); session.start(wifi: settings.wifi.trimmingCharacters(in: .whitespaces), phone: "Pagdandi") }
    func disconnect() { session.stop(); if !riding { background(false) } }

    /// Down changes the page. On the map, left and right zoom. On a list they move, and press picks.
    func stick(_ s: Conversation.Stick) {
        viewSince = Date()
        switch (view, s) {
        case (_, .down):
            var i = view.rawValue; repeat { i = (i + 1) % View.allCases.count; view = View(rawValue: i)! } while view == .music && !music.on || view == .weather && weather == nil || view == .photo && photo == nil
            if view == .fuel { loadFuel() }
        case (.map, .left): zoom = min(8, zoom * 1.5)
        case (.map, .right): zoom = max(0.35, zoom / 1.5)
        case (.map, .press): if route != nil { whole = whole == nil ? Date() : nil } else { view = .fuel; loadFuel() }
        case (.fuel, .left): chosen = max(0, chosen - 1)
        case (.fuel, .right): chosen = min(max(0, fuel.count - 1), chosen + 1)
        case (.fuel, .press): if fuel.indices.contains(chosen) { detour(fuel[chosen]) }; view = .map
        case (.music, .left): music.previous()
        case (.music, .right): music.next()
        case (.music, .press): music.playPause()
        default: view = .map
        }
        refresh()
    }

    private func loadFuel() { chosen = 0; fuel = here.flatMap { h in library.roads(h.at, h.at)?.nearest(.fuel, to: h.at, limit: 12) } ?? [] }

    /// Adds a stop on the way without touching the phone.
    private func detour(_ p: Place) {
        guard let h = here, let f = library.roads(h.at, p.at) else { return }
        let rest = route.flatMap { r in r.fixed ? nil : r.stops.filter { $0 > (now?.done ?? 0) + 50 }.map { r.track.at($0) } } ?? [], o = settings.options
        stops.insert(SavedPlace(name: p.name, detail: p.detail, lat: p.at.lat, lon: p.at.lon), at: 0); plan += 1; let mine = plan
        work.async { let r = try? Router(f).route(h.at, through: [p.at] + rest, heading: h.course, options: o); DispatchQueue.main.async { if let r, mine == self.plan { self.start(r) } } }
    }

    private func isNight() -> Bool { settings.light == "night" || settings.light == "auto" && (here.map { Sun.height($0.at, Date().timeIntervalSince1970) < -1 } ?? false) }

    /// Works out the picture for the dash. The preview on the phone uses the same one.
    func refresh() {
        let f = here, kmh = Int(((f?.speed ?? 0) * 3.6).rounded()), card = guide != nil
        var s = DashScreen.Shown(), c = Scene(at: now?.at ?? f?.at ?? Point(20.6, 78.9), heading: now?.heading ?? f?.course ?? 0, metresAcross: f == nil ? 2_000_000 : 700, night: isNight())
        // Look further ahead at speed, and closer before a turn.
        let auto = 520 + Double(kmh) * 14, near = now.map { $0.card.toTurn < 250 && $0.card.toTurn > 0 } ?? false
        if f != nil { c.metresAcross = (near ? min(auto, 600) : auto) * zoom }
        c.arrow = f != nil; c.route = route?.track; c.done = now?.done ?? 0; c.turnCard = card; c.limit = (now?.limit).flatMap { $0 > 0 ? $0 : nil }
        if let r = route { c.marks = r.stops.map { r.track.at($0) } }
        if settings.speed, f != nil { c.speed = kmh; c.altitude = Int(height) }
        if status != .off || riding { if rerouting { c.note = "New route" } else if let r = route, r.fixed, now?.needsRoute == true { c.note = "Off the track" } else if f.map({ $0.accuracy > 100 }) ?? true { c.note = "Weak GPS" } }
        if let w = whole, let r = route {
            if Date().timeIntervalSince(w) > 12 { whole = nil } else {
                let left = r.track.points.dropFirst(r.track.index(after: c.done)), la = left.map(\.lat) + [c.at.lat], lo = left.map(\.lon) + [c.at.lon]
                let mid = Point((la.min()! + la.max()!) / 2, (lo.min()! + lo.max()!) / 2)
                let tall = metres(Point(la.min()!, mid.lon), Point(la.max()!, mid.lon)), wide = metres(Point(mid.lat, lo.min()!), Point(mid.lat, lo.max()!))
                c.metresAcross = max(800, wide * 1.6, tall * 2.6); c.heading = 0; c.at = Point(mid.lat - c.metresAcross * 64 / 526 / 111_195, mid.lon); c.arrow = false; c.marks.append(f?.at ?? mid); s.speed = 0
            }
        } else { s.speed = f?.speed ?? 0 }
        s.scene = c; s.time = f?.time ?? 0; s.onRoute = now != nil && whole == nil && !(now!.needsRoute) && f != nil && metres(now!.at, route!.track.at(now!.done)) < 3
        if view != .map, view != .fuel, Date().timeIntervalSince(viewSince) > 60, near { view = .map }
        switch view {
        case .map: break
        case .trip:
            let a = now.map { u in [Page.Row("left", Self.far(Double(u.card.toEnd))), Page.Row("arrive", Self.clock(u.card.arriveAt ?? 0)), Page.Row("height", "\(Int(height)) m")] }
            s.page = .figures(title: "Trip", big: "\(kmh)", unit: "km/h", rows: a ?? [.init("ridden", Self.far(log?.metres ?? 0)), .init("height", "\(Int(height)) m")])
        case .fuel: s.page = fuel.isEmpty ? .message(title: "No fuel found", text: "Nothing within 100 km on this map") : .list(title: "Fuel nearby", rows: fuel.map { .init($0.name, Self.far($0.away ?? 0)) }, chosen: chosen)
        case .weather: if let w = weather { s.page = .figures(title: "Weather here", big: "\(w.degrees)°", unit: w.words, rows: [.init("rain, 3 h", "\(w.rain)%"), .init("wind", "\(w.wind) km/h")]) }
        case .photo: if let p = photo { s.page = .photo(p) }
        case .music: s.page = music.song.map { .message(title: $0.title.isEmpty ? "Unknown song" : $0.title, text: $0.artist + ($0.playing ? "" : " (paused)")) } ?? .message(title: "No music", text: settings.music == "spotify" ? "Play something in Spotify" : "Play something in Apple Music")
        }
        screen.set(s)
    }

    static func far(_ m: Double) -> String { m < 1000 ? "\(Int(m / 10) * 10) m" : m < 10_000 ? String(format: "%.1f km", m / 1000) : "\(Int((m / 1000).rounded())) km" }
    static func clock(_ m: Int) -> String { String(format: "%02d:%02d", (m / 60) % 24, m % 60) }
    static func long(_ s: Double) -> String { let m = Int(s / 60); return m < 60 ? "\(max(1, m)) min" : "\(m / 60) h \(m % 60) min" }
}
