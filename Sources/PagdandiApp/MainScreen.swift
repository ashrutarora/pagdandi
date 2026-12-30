import DashCore
import DashLink
import Roads
import SwiftUI

public struct PagdandiView: View {
    @StateObject private var ride = Ride()
    public init() {}
    public var body: some View { MainScreen(ride: ride, library: ride.library) }
    #if os(iOS)
    /// iOS calls this when downloads finish while the app is closed.
    public static func wake(_ done: @escaping () -> Void) { Library.wake = done }
    #endif
}

struct MainScreen: View {
    enum Sheet: String, Identifiable { case search, maps, dash, rides, settings; var id: String { rawValue } }
    @ObservedObject var ride: Ride
    @ObservedObject var library: Library
    @Keep private var centre: Point?
    @Keep private var across = 2500.0
    @Keep private var sheet: Sheet?
    @Keep private var held: SavedPlace?
    @Keep private var picked = 0
    @Keep private var ending = false
    @Environment(\.colorScheme) private var scheme

    private var choice: Choice? { ride.choices.indices.contains(picked) ? ride.choices[picked] : ride.choices.first }

    var body: some View {
        ZStack {
            MapCanvas(ride: ride, centre: $centre, across: $across, marks: held.map { [$0.at] } ?? ride.stops.map(\.at), route: ride.riding ? ride.route?.track : choice?.route.track, done: ride.now?.done ?? 0, night: scheme == .dark) { p in
                if !ride.riding { held = SavedPlace(name: "Dropped pin", detail: String(format: "%.5f, %.5f", p.lat, p.lon), lat: p.lat, lon: p.lon) }
            }.ignoresSafeArea()
            VStack(spacing: 10) {
                if ride.riding { TurnBanner(ride: ride) } else { searchBar }
                if let p = ride.problem ?? (ride.denied ? "Pagdandi cannot see your location. Allow it in the Settings app, under Pagdandi." : nil) { Notice(text: p) { ride.problem = nil } }
                HStack { Spacer(); round("location.fill", "Show where I am") { ride.locate(); centre = nil; across = 1500 }.opacity(centre == nil ? 0.55 : 1) }
                Spacer(minLength: 0)
                panel
            }.padding(.horizontal, 12).padding(.top, 6).frame(maxWidth: 560)
        }
        .tint(Look.red)
        .onAppear { ride.locate(); if ProcessInfo.processInfo.environment["PAGDANDI_SHEET"] != nil { sheet = Sheet(rawValue: ProcessInfo.processInfo.environment["PAGDANDI_SHEET"]!) } }
        .onOpenURL { u in
            // A GPX file opened from Files, Mail or another app.
            guard u.isFileURL else { return }
            let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: u), !GPX.read(d).tracks.isEmpty { try? d.write(to: Store.sub("Tracks").appendingPathComponent(u.lastPathComponent)); sheet = .rides } else { ride.problem = "\(u.lastPathComponent) has no track or route in it." }
        }
        .onChange(of: ride.choices.map(\.route.metres)) { _, _ in picked = 0; frame() }
        .onChange(of: ride.riding) { _, on in if on { centre = nil; across = 1200 } }
        .sheet(item: $sheet) { s in
            Group { switch s {
            case .search: SearchScreen(ride: ride, adding: !ride.stops.isEmpty)
            case .maps: MapsScreen(library: library)
            case .dash: DashScreenSetup(ride: ride)
            case .rides: RidesScreen(ride: ride)
            case .settings: SettingsScreen(ride: ride)
            } }.tint(Look.red)
        }
        .confirmationDialog("End this ride?", isPresented: $ending, titleVisibility: .visible) { Button("End ride", role: .destructive) { ride.finish() } }
    }

    /// Shows the whole route, above the panel.
    private func frame() {
        guard let t = choice?.route.track else { return }
        let la = t.points.map(\.lat), lo = t.points.map(\.lon), mid = Point((la.min()! + la.max()!) / 2, (lo.min()! + lo.max()!) / 2)
        let tall = metres(Point(la.min()!, mid.lon), Point(la.max()!, mid.lon)), wide = metres(Point(mid.lat, lo.min()!), Point(mid.lat, lo.max()!))
        across = max(800, wide * 1.3, tall * 1.15); centre = Point(mid.lat - across * 0.22 / 111_195, mid.lon)
    }

    private var searchBar: some View {
        Button { sheet = .search } label: {
            HStack(spacing: 10) { Image(systemName: "magnifyingglass"); Text(ride.stops.isEmpty ? "Where to?" : "Add a stop"); Spacer() }
                .font(.title3).foregroundStyle(.secondary).padding(.horizontal, 16).frame(minHeight: 54).background(Look.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).shadow(color: .black.opacity(0.16), radius: 8, y: 3)
        }.buttonStyle(.plain).disabled(!library.hasMaps)
    }

    private func round(_ icon: String, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).font(.title3).foregroundStyle(Look.red).frame(width: 50, height: 50).background(Look.paper, in: Circle()).shadow(color: .black.opacity(0.16), radius: 6, y: 2) }.buttonStyle(.plain).accessibilityLabel(name)
    }

    @ViewBuilder private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            if ride.riding { riding } else if let h = held { pin(h) } else if ride.planning { HStack(spacing: 12) { ProgressView(); Text("Finding routes"); Spacer(); Button("Cancel") { ride.clear() } }.frame(minHeight: 44) } else if !ride.choices.isEmpty { routes } else if !library.hasMaps { welcome } else { idle }
        }
        .padding(16).background(Look.paper, in: RoundedRectangle(cornerRadius: 22, style: .continuous)).shadow(color: .black.opacity(0.18), radius: 12, y: 4).padding(.bottom, 8)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Start with a map").font(.title2.bold())
            Text("Maps, routes and search all live on your phone, so they work with no signal. Download over Wi-Fi first.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let p = library.progress.first { ProgressView(value: p.value) { Text("Downloading, \(Int(p.value * 100))%").monospacedDigit() } }
            Button("Choose a map") { sheet = .maps }.buttonStyle(MainButton())
        }
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { sheet = .dash } label: {
                HStack(spacing: 12) {
                    Image(systemName: ride.status == .showing ? "checkmark.circle.fill" : "gauge.with.dots.needle.33percent").font(.title2).foregroundStyle(ride.status == .showing ? .green : Look.red)
                    VStack(alignment: .leading, spacing: 2) { Text("Tripper Dash").font(.headline); Text(ride.status.words(named: !ride.settings.wifi.isEmpty)).font(.subheadline).foregroundStyle(.secondary) }
                    Spacer(); Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if ride.status == .showing || ride.status == .pairing { DashPreview(ride: ride) }
            ForEach(ride.recent.prefix(2)) { p in PlaceRow(name: p.name, detail: p.detail, icon: "clock", away: ride.here.map { metres($0.at, p.at) }) { ride.go(to: p) } }
            Button("Ride without a route") { ride.start(nil) }.buttonStyle(SideButton())
            HStack { tab("Rides", "point.topleft.down.to.point.bottomright.curvepath", .rides); tab("Maps", "square.and.arrow.down", .maps); tab("Settings", "gearshape", .settings) }
        }
    }
    private func tab(_ n: String, _ i: String, _ s: Sheet) -> some View { Button { sheet = s } label: { VStack(spacing: 4) { Image(systemName: i).font(.title3); Text(n).font(.footnote) }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle()) }.buttonStyle(.plain) }

    private func pin(_ h: SavedPlace) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { VStack(alignment: .leading) { Text(h.name).font(.title3.bold()); Text(h.detail).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }; Spacer(); Button { held = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("Remove pin") }
            HStack { if !ride.stops.isEmpty { Button("Add stop") { held = nil; ride.add(stop: h) }.buttonStyle(SideButton()) }; Button("Ride here") { held = nil; ride.go(to: h) }.buttonStyle(MainButton()) }
        }
    }

    private var routes: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(ride.stops) { s in
                HStack { Image(systemName: s == ride.stops.last ? "flag.checkered" : "smallcircle.filled.circle").foregroundStyle(Look.red).frame(width: 26); Text(s.name).font(.headline).lineLimit(1); Spacer(); Button { ride.remove(stop: s) } label: { Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.secondary).frame(width: 44, height: 32) }.accessibilityLabel("Remove \(s.name)") }
            }
            Divider()
            ForEach(Array(ride.choices.enumerated()), id: \.offset) { i, c in
                Button { picked = i; frame() } label: {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) { Text(c.title).font(.headline); Text(Ride.far(c.route.metres) + (c.route.unpaved > 300 ? ", \(Ride.far(c.route.unpaved)) unpaved" : "")).font(.subheadline).foregroundStyle(.secondary)
                            if c.closed > 0 { Text("Part of this road is reported closed").font(.subheadline.weight(.semibold)).foregroundStyle(Look.red) }
                            else if let d = c.delay { Text(d >= 60 ? "\(Ride.long(d)) of traffic delay" : "No reported delays").font(.subheadline).foregroundStyle(d >= 300 ? Look.red : .secondary) } }
                        Spacer(); Text(Ride.long(c.route.seconds)).font(.title3.bold()).monospacedDigit()
                    }.padding(12).background(Look.red.opacity(i == picked ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(i == picked ? .isSelected : [])
            }
            HStack { Button("Preview") { if let c = choice { ride.startDemo(c.route) } }.buttonStyle(SideButton()); Button("Start") { ride.start(choice?.route) }.buttonStyle(MainButton()) }
        }
    }

    private var riding: some View {
        VStack(spacing: 14) {
            DashPreview(ride: ride)
            HStack(alignment: .firstTextBaseline) {
                if let n = ride.now { figure(Ride.clock(n.card.arriveAt ?? 0), "arrive"); figure(Ride.long(n.secondsLeft), "left"); figure(Ride.far(Double(n.card.toEnd)), "to go") }
                else { figure("\(Int((ride.here?.speed ?? 0) * 3.6))", "km/h"); figure(Ride.far(ride.log?.metres ?? 0), "ridden"); figure("\(Int(ride.height)) m", "height") }
            }
            HStack {
                Button { ride.settings.voice.toggle() } label: { Label(ride.settings.voice ? "Voice on" : "Voice off", systemImage: ride.settings.voice ? "speaker.wave.2.fill" : "speaker.slash.fill") }.buttonStyle(SideButton())
                Button(ride.demo ? "End preview" : "End ride") { if ride.demo || ride.now?.arrived == true { ride.finish() } else { ending = true } }.buttonStyle(MainButton())
            }
        }
    }
    private func figure(_ v: String, _ n: String) -> some View { VStack(spacing: 2) { Text(v).font(.title2.bold()).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1); Text(n).font(.footnote).foregroundStyle(.secondary) }.frame(maxWidth: .infinity) }
}

extension DashSession.Status {
    func words(named: Bool) -> String {
        switch self { case .off: return named ? "Not connected" : "Set up once for your bike"; case .searching: return "Looking for the dash"; case .pairing: return "Connecting"; case .showing: return "Connected"; case .wrongName: return "The Wi-Fi name does not match the dash"; case .noWifi: return "Join the dash's Wi-Fi first" }
    }
}

struct TurnBanner: View {
    @ObservedObject var ride: Ride
    var body: some View {
        if let u = ride.now {
            HStack(spacing: 14) {
                Image(systemName: Turn.symbol(u.card.turn)).font(.system(size: 34, weight: .bold)).frame(width: 48)
                VStack(alignment: .leading, spacing: 2) { Text(u.arrived ? "You have arrived" : Ride.far(Double(u.card.toTurn))).font(.title.bold()).monospacedDigit(); if !u.arrived, u.card.title != "Pagdandi" { Text(u.card.title).font(.headline).lineLimit(2).opacity(0.85) } }
                Spacer(minLength: 0)
                if u.limit > 0 { Text("\(u.limit)").font(.headline).foregroundStyle(.black).frame(width: 44, height: 44).background(.white, in: Circle()).overlay(Circle().stroke(Look.red, lineWidth: 5)).accessibilityLabel("Limit \(u.limit)") }
            }.foregroundStyle(.white).padding(16).background(Look.dark, in: RoundedRectangle(cornerRadius: 20, style: .continuous)).shadow(color: .black.opacity(0.2), radius: 8, y: 3).accessibilityElement(children: .combine)
        }
    }
}

struct Notice: View {
    var text: String, close: () -> Void
    var body: some View { HStack(alignment: .top) { Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true); Spacer(); Button(action: close) { Image(systemName: "xmark").font(.footnote.bold()).frame(width: 32, height: 24) }.accessibilityLabel("Dismiss") }.foregroundStyle(Look.dark).padding(14).background(Look.amber, in: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
}

struct PlaceRow: View {
    var name: String, detail: String, icon: String, away: Double?, act: () -> Void
    var body: some View {
        Button(action: act) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(Look.red).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) { Text(name).font(.body.weight(.medium)).lineLimit(1); if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) } }
                Spacer(); if let a = away { Text(Ride.far(a)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary) }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
