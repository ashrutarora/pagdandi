import DashCore
import DashLink
import PhotosUI
import Roads
import SwiftUI
import UniformTypeIdentifiers

extension Place.Kind {
    var icon: String {
        switch self { case .city, .town: return "building.2"; case .village: return "house"; case .area: return "mappin"; case .pass: return "mountain.2"; case .fuel: return "fuelpump"; case .hospital: return "cross.case"; case .stay: return "bed.double"; case .food: return "fork.knife"; case .sight: return "camera"; case .repair: return "wrench.and.screwdriver"; case .cash: return "banknote"; case .station: return "tram"; case .other: return "mappin" }
    }
}

struct SearchScreen: View {
    @ObservedObject var ride: Ride
    var adding: Bool
    @Keep private var text = ""
    @Keep private var found: [Place] = []
    @Keep private var note: String?
    @Keep private var opening = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if opening { HStack(spacing: 12) { ProgressView(); Text("Opening the link") } }
                if let note { Text(note).foregroundStyle(.secondary) }
                if text.isEmpty {
                    Section("Nearby") {
                        ForEach([(Place.Kind.fuel, "Fuel"), (.repair, "Repair"), (.hospital, "Hospital or clinic"), (.stay, "Place to stay"), (.food, "Food"), (.cash, "Cash")], id: \.1) { k, n in
                            NavigationLink { NearbyScreen(ride: ride, kind: k, name: n) { pick($0) } } label: { Label { Text(n) } icon: { Image(systemName: k.icon).foregroundStyle(Look.red) } }
                        }
                    }
                    if !ride.saved.isEmpty { Section("Saved") { ForEach(ride.saved) { row($0, "star.fill") } } }
                    if !ride.recent.isEmpty { Section("Recent") { ForEach(ride.recent) { row($0, "clock") } } }
                } else {
                    ForEach(Array(found.enumerated()), id: \.offset) { _, p in let s = SavedPlace(name: p.name, detail: p.detail, lat: p.at.lat, lon: p.at.lon); row(s, p.kind.icon) }
                    if found.isEmpty, note == nil, !opening { Text("Nothing by that name on your maps. Try a shorter word, or paste a Google Maps link.").foregroundStyle(.secondary) }
                }
            }
            .searchable(text: $text, prompt: "Place, or a Google Maps link").navigationTitle(adding ? "Add a stop" : "Where to?")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { PasteButton(payloadType: String.self) { s in if let t = s.first { DispatchQueue.main.async { read(t) } } } }
            }
            .onChange(of: text) { _, t in read(t) }
        }
    }

    private func row(_ p: SavedPlace, _ icon: String) -> some View {
        PlaceRow(name: p.name, detail: p.detail, icon: icon, away: ride.here.map { metres($0.at, p.at) }) { pick(p) }
            .swipeActions { Button(ride.saved.contains(p) ? "Unsave" : "Save") { ride.toggleSaved(p) }.tint(Look.red) }
            .contextMenu { Button(ride.saved.contains(p) ? "Remove from saved" : "Save this place") { ride.toggleSaved(p) } }
    }
    private func pick(_ p: SavedPlace) { dismiss(); if adding { ride.add(stop: p) } else { ride.go(to: p) } }

    private func read(_ t: String) {
        note = nil
        switch SharedPlace.read(t) {
        case .point(let p, let n)?: pick(SavedPlace(name: n ?? "Shared place", detail: String(format: "%.5f, %.5f", p.lat, p.lon), lat: p.lat, lon: p.lon))
        case .follow(let u)?: open(u)
        case .words(let w)?: if text != w, t != text { text = w }; let here = ride.here?.at, l = ride.library; DispatchQueue.global(qos: .userInitiated).async { let r = l.search(w, near: here); DispatchQueue.main.async { if text.trimmingCharacters(in: .whitespacesAndNewlines) == w { found = r } } }
        case nil: found = []; if !t.isEmpty { note = "That link is not from Google Maps or Apple Maps." }
        }
    }

    /// Short links carry nothing by themselves. This needs internet.
    private func open(_ u: URL) {
        opening = true
        Task { @MainActor in
            defer { opening = false }
            guard let (d, r) = try? await URLSession.shared.data(from: u) else { note = "Opening a short link needs internet."; return }
            let place = r.url.flatMap { SharedPlace.link($0) }
            if case .point(let p, let n)? = place { pick(SavedPlace(name: n ?? "Shared place", detail: "", lat: p.lat, lon: p.lon)); return }
            if let p = SharedPlace.page(String(decoding: d, as: UTF8.self)) { var n = "Shared place"; if case .words(let w)? = place { n = w }; pick(SavedPlace(name: n, detail: "", lat: p.lat, lon: p.lon)); return }
            if case .words(let w)? = place { text = w.split(separator: ",").first.map(String.init) ?? w; note = "The link only had a name, so here is what matches it." } else { note = "No place found in that link." }
        }
    }
}

struct NearbyScreen: View {
    @ObservedObject var ride: Ride
    var kind: Place.Kind, name: String, pick: (SavedPlace) -> Void
    @Keep private var found: [Place]?
    var body: some View {
        List {
            if let f = found { if f.isEmpty { Text("None within 100 km on this map.").foregroundStyle(.secondary) }; ForEach(Array(f.enumerated()), id: \.offset) { _, p in PlaceRow(name: p.name, detail: p.detail, icon: kind.icon, away: p.away) { pick(SavedPlace(name: p.name, detail: p.detail, lat: p.at.lat, lon: p.at.lon)) } } }
            else if ride.here == nil { Text("Waiting for your location.").foregroundStyle(.secondary) } else { ProgressView() }
        }.navigationTitle(name).task(id: ride.here == nil) { if let h = ride.here { let l = ride.library, k = kind; found = await Task.detached { l.nearest(k, h.at) }.value } }
    }
}

struct MapsScreen: View {
    @ObservedObject var library: Library
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                if let p = library.problem { Text(p).foregroundStyle(Look.red) }
                Section {
                    if library.packs.isEmpty { library.looking ? AnyView(ProgressView()) : AnyView(Button("Try again") { library.look() }) }
                    ForEach(library.packs) { p in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) { Text(p.name).font(.headline); Spacer(); Text(Library.size(library.has(p) ? p.unpacked : p.bytes)).font(.subheadline).foregroundStyle(.secondary) }
                            Text(p.detail).font(.subheadline).foregroundStyle(.secondary)
                            if let v = library.progress[p.id] { ProgressView(value: v).accessibilityLabel("Downloading \(p.name)"); HStack { Text(v >= 0.999 ? "Unpacking" : "\(Int(v * 100))%").font(.subheadline).monospacedDigit(); Spacer(); Button("Cancel") { library.cancel(p) }.buttonStyle(.borderless) } }
                            else if library.has(p) { HStack { Label("On this phone", systemImage: "checkmark").font(.subheadline); Spacer(); Button("Remove", role: .destructive) { library.remove(p) }.buttonStyle(.borderless) } }
                            else { Button("Download") { library.get(p) }.buttonStyle(.borderless).frame(minHeight: 32) }
                        }.padding(.vertical, 4)
                    }
                } footer: { Text("Map data from OpenStreetMap contributors, under the Open Database Licence. Map tiles by Protomaps.") }
            }.navigationTitle("Maps").toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }.onAppear { library.look() }
        }
    }
}

struct DashScreenSetup: View {
    @ObservedObject var ride: Ride
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section { DashPreview(ride: ride).listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)) } footer: { Text("This is what your dash shows.") }
                Section {
                    Text("On the bike, set the Tripper to its Digital screen. The dash then makes its own Wi-Fi, named RE and some numbers.")
                    Text("On the iPhone, open Settings, then Wi-Fi, and join it. The password is 12345678.")
                    TextField("Wi-Fi name, like RE_AB12_250101", text: $ride.settings.wifi).autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.characters)
                        #endif
                } header: { Text("Set up once") } footer: { Text("Type the name exactly. The dash checks it before it lets the phone in.") }
                Section {
                    LabeledContent("Status", value: ride.status.words(named: true))
                    if ride.status == .off { Button("Connect") { ride.connect() }.disabled(ride.settings.wifi.isEmpty) } else { Button("Disconnect") { ride.disconnect() } }
                }
                Section("Joystick") {
                    LabeledContent("Down", value: "Next page"); LabeledContent("Left, right", value: "Zoom, or move in a list"); LabeledContent("Press", value: "Whole route, or pick from a list")
                }
            }.formStyle(.grouped).navigationTitle("Tripper Dash").toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct RidesScreen: View {
    @ObservedObject var ride: Ride
    @Keep private var rides: [RideLog] = []
    @Keep private var tracks: [URL] = []
    @Keep private var importing = false
    @Keep private var note: String?
    @Environment(\.dismiss) private var dismiss
    private let folder = Store.sub("Tracks")

    var body: some View {
        NavigationStack {
            List {
                if let note { Text(note).foregroundStyle(Look.red) }
                Section("Tracks to follow") {
                    ForEach(tracks, id: \.self) { u in Button { follow(u) } label: { Label(u.deletingPathExtension().lastPathComponent, systemImage: "point.topleft.down.to.point.bottomright.curvepath").frame(minHeight: 36) } }
                        .onDelete { for i in $0 { try? FileManager.default.removeItem(at: tracks[i]) }; load() }
                    Button("Add a GPX file") { importing = true }
                }
                Section("Your rides") {
                    if rides.isEmpty { Text("Rides are recorded by themselves and stay on this phone.").foregroundStyle(.secondary) }
                    ForEach(rides) { r in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) { Text(r.started.formatted(date: .abbreviated, time: .shortened)).font(.headline); Text("\(Ride.far(r.metres)), \(Ride.long(r.moving)), top \(Int(r.top * 3.6)) km/h").font(.subheadline).foregroundStyle(.secondary) }
                            Spacer(); if let f = file(r) { ShareLink(item: f) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }.accessibilityLabel("Share as GPX") }
                        }
                    }.onDelete { for i in $0 { Library.delete(rides[i]) }; load() }
                }
            }.navigationTitle("Rides").toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }.onAppear(perform: load)
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml]) { r in
                guard case .success(let u) = r else { return }
                let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
                guard let d = try? Data(contentsOf: u), !GPX.read(d).tracks.isEmpty else { note = "\(u.lastPathComponent) has no track or route in it."; return }
                try? d.write(to: folder.appendingPathComponent(u.lastPathComponent)); note = nil; load()
            }
        }
    }
    private func load() { rides = Library.rides(); tracks = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension.lowercased() == "gpx" }.sorted { $0.lastPathComponent < $1.lastPathComponent } }
    private func follow(_ u: URL) {
        guard let d = try? Data(contentsOf: u) else { return }; let g = GPX.read(d)
        guard let t = Track(g.tracks.flatMap(\.points)) else { note = "That track could not be read."; return }
        dismiss(); ride.follow(t, name: g.name ?? u.deletingPathExtension().lastPathComponent)
    }
    private func file(_ r: RideLog) -> URL? { let u = FileManager.default.temporaryDirectory.appendingPathComponent("Ride \(Int(r.started.timeIntervalSince1970)).gpx"); if !FileManager.default.fileExists(atPath: u.path) { try? r.gpx.write(to: u, atomically: true, encoding: .utf8) }; return u }
}

struct MusicSettings: View {
    @ObservedObject var ride: Ride
    @ObservedObject var spotify: Spotify
    var body: some View {
        Section {
            Picker("Player", selection: $ride.settings.music) { Text("None").tag("none"); Text("Spotify").tag("spotify"); Text("Apple Music").tag("apple") }
            if ride.settings.music == "spotify" {
                if spotify.signedIn { LabeledContent("Spotify", value: "Signed in"); Button("Sign out", role: .destructive) { spotify.signOut() } }
                else {
                    TextField("Spotify Client ID", text: $ride.settings.spotifyID).autocorrectionDisabled()
                    Button("Sign in to Spotify") { spotify.signIn(ride.settings.spotifyID.trimmingCharacters(in: .whitespaces)) }.disabled(ride.settings.spotifyID.count < 20)
                    Link("Make a Client ID", destination: URL(string: "https://developer.spotify.com/dashboard")!)
                }
                if let p = spotify.problem { Text(p).foregroundStyle(Look.red) }
            }
        } header: { Text("Music") } footer: { if ride.settings.music == "spotify" { Text("On Spotify's page, create an app and add the redirect address pagdandi://spotify. This needs Spotify Premium, and mobile data while you ride.") } }
    }
}

struct SettingsScreen: View {
    @ObservedObject var ride: Ride
    @Keep private var chosen: PhotosPickerItem?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section { Toggle("Avoid unpaved roads", isOn: $ride.settings.avoidUnpaved); Toggle("Avoid ferries", isOn: $ride.settings.avoidFerries); Toggle("Use expressways", isOn: $ride.settings.expressways) } header: { Text("Routes") } footer: { Text("Motorcycles are banned on most Indian expressways, so they are off by default.") }
                Section("Voice") { Toggle("Speak directions", isOn: $ride.settings.voice); Picker("Language", selection: $ride.settings.tongue) { Text("English").tag("en-IN"); Text("हिन्दी").tag("hi-IN") } }
                Section { Picker("Colours", selection: $ride.settings.light) { Text("By sunset").tag("auto"); Text("Day").tag("day"); Text("Night").tag("night") }; Toggle("Speed and height on the map", isOn: $ride.settings.speed)
                    PhotosPicker(ride.photo == nil ? "Add a photo page" : "Change the photo page", selection: $chosen, matching: .images)
                    if ride.photo != nil { Button("Remove the photo", role: .destructive) { ride.set(photo: nil) } }
                } header: { Text("Dash") }
                Section { Toggle("Weather page", isOn: $ride.settings.weather) } footer: { Text("Weather comes from Open-Meteo, which is sent your position to about a kilometre.") }
                MusicSettings(ride: ride, spotify: ride.music.spotify)
                Section {
                    Toggle("Live traffic and closures", isOn: $ride.settings.traffic)
                    if ride.settings.traffic { SecureField("TomTom key", text: $ride.trafficKey).autocorrectionDisabled(); Link("Get a free key from TomTom", destination: URL(string: "https://developer.tomtom.com")!) }
                } header: { Text("Traffic") } footer: { Text("Needs mobile data and your own key. TomTom is sent the area around your route. Small mountain roads are often not covered, so ask locally about closed passes.") }
                Section { Text("Set your route before you ride, and keep your eyes on the road. Maps can be wrong and roads close.") }
            }.formStyle(.grouped).navigationTitle("Settings").onChange(of: chosen) { _, c in Task { @MainActor in if let d = try? await c?.loadTransferable(type: Data.self) { ride.set(photo: d) } } }.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
