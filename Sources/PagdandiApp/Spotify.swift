import AuthenticationServices
import Combine
import CryptoKit
import Foundation
import Security

/// Small secrets, kept in the phone's keychain and never in a file.
enum Secret {
    private static func query(_ k: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "pagdandi", kSecAttrAccount: k] }
    static func get(_ k: String) -> String? {
        var q = query(k), r: CFTypeRef?; q[kSecReturnData] = true
        return SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess ? (r as? Data).map { String(decoding: $0, as: UTF8.self) } : nil
    }
    static func set(_ k: String, _ v: String?) {
        SecItemDelete(query(k) as CFDictionary); guard let v, !v.isEmpty else { return }
        // Readable while locked, because that is when the ride happens.
        var q = query(k); q[kSecValueData] = Data(v.utf8); q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly; SecItemAdd(q as CFDictionary, nil)
    }
}

/// Spotify's web service: signing in without a secret (PKCE), reading the song, and changing it.
package final class SpotifyTalk {
    package struct Song: Equatable { package var title: String, album: String, artist: String, playing: Bool
        package init(title: String, album: String, artist: String, playing: Bool) { self.title = title; self.album = album; self.artist = artist; self.playing = playing } }
    package enum Trouble: Error, Equatable { case signedOut, needsPremium, busy(Int), other(Int) }
    package typealias Send = (URLRequest) async throws -> (Data, Int, Int)
    static let back = "pagdandi://spotify"
    private let id: String, send: Send, keep: (String?) -> Void, now: () -> Date
    private var refresh: String?, access = "", until = Date.distantPast

    package init(id: String, refresh: String?, send: @escaping Send, now: @escaping () -> Date = Date.init, keep: @escaping (String?) -> Void) { self.id = id; self.refresh = refresh; self.send = send; self.now = now; self.keep = keep }

    package static func challenge(_ verifier: String) -> String { web(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    static func web(_ d: Data) -> String { d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    package func page(verifier: String, state: String) -> URL {
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = ["client_id": id, "response_type": "code", "redirect_uri": Self.back, "state": state, "scope": "user-read-playback-state user-modify-playback-state", "code_challenge_method": "S256", "code_challenge": Self.challenge(verifier)].map { URLQueryItem(name: $0, value: $1) }
        return c.url!
    }

    package func signIn(code: String, verifier: String) async throws { try await token(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.back, "client_id": id, "code_verifier": verifier]) }

    private func token(_ form: [String: String]) async throws {
        struct Reply: Decodable { var access_token: String, expires_in: Double, refresh_token: String? }
        var r = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!); r.httpMethod = "POST"; r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        r.httpBody = Data(form.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: safe)!)" }.joined(separator: "&").utf8)
        let (d, s, _) = try await send(r)
        // 400 means the sign-in itself is no longer good. Anything else may pass, so it is kept.
        if s == 400 || s == 401 { refresh = nil; keep(nil); throw Trouble.signedOut }
        guard s == 200, let t = try? JSONDecoder().decode(Reply.self, from: d) else { throw Trouble.other(s) }
        access = t.access_token; until = now().addingTimeInterval(t.expires_in - 60)
        if let n = t.refresh_token { refresh = n; keep(n) } // a new one replaces the old one, which stops working
    }

    private func call(_ method: String, _ path: String) async throws -> (Data, Int) {
        for again in [true, false] {
            if now() >= until { guard let f = refresh else { throw Trouble.signedOut }; try await token(["grant_type": "refresh_token", "refresh_token": f, "client_id": id]) }
            var r = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player" + path)!); r.httpMethod = method; r.setValue("Bearer " + access, forHTTPHeaderField: "Authorization"); r.timeoutInterval = 10
            if method != "GET" { r.setValue("0", forHTTPHeaderField: "Content-Length") }
            let (d, s, wait) = try await send(r)
            switch s { case 200...299: return (d, s); case 401 where again: until = .distantPast; case 403: throw Trouble.needsPremium; case 429: throw Trouble.busy(max(5, wait)); default: throw Trouble.other(s) }
        }
        throw Trouble.signedOut
    }

    /// nil when nothing is playing.
    package func song() async throws -> Song? {
        struct Reply: Decodable { struct Named: Decodable { var name: String }; struct Item: Decodable { var name: String, album: Named?, artists: [Named]?, show: Named? }; var is_playing: Bool, item: Item? }
        let (d, s) = try await call("GET", "/currently-playing?additional_types=track,episode"); if s == 204 || d.isEmpty { return nil }
        guard let r = try? JSONDecoder().decode(Reply.self, from: d), let i = r.item else { return nil }
        return Song(title: i.name, album: i.album?.name ?? "", artist: i.artists?.map(\.name).joined(separator: ", ") ?? i.show?.name ?? "", playing: r.is_playing)
    }
    package func next() async throws { _ = try await call("POST", "/next") }
    package func previous() async throws { _ = try await call("POST", "/previous") }
    package func play(_ on: Bool) async throws { _ = try await call("PUT", on ? "/play" : "/pause") }
}

/// Used from the main thread only.
final class Spotify: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var signedIn = Secret.get("spotify") != nil
    @Published private(set) var problem: String?
    var onSong: (SpotifyTalk.Song?) -> Void = { _ in }
    private var talk: SpotifyTalk?, id = "", loop: Task<Void, Never>?, session: ASWebAuthenticationSession?, song: SpotifyTalk.Song?

    func presentationAnchor(for s: ASWebAuthenticationSession) -> ASPresentationAnchor { MainActor.assumeIsolated { ASPresentationAnchor() } }

    private func ready(_ id: String) -> SpotifyTalk {
        if let t = talk, id == self.id { return t }
        self.id = id
        let t = SpotifyTalk(id: id, refresh: Secret.get("spotify"), send: { r in
            let (d, a) = try await URLSession.shared.data(for: r); let h = a as? HTTPURLResponse
            return (d, h?.statusCode ?? 0, Int(h?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0)
        }) { v in Secret.set("spotify", v); DispatchQueue.main.async { self.signedIn = v != nil } }
        talk = t; return t
    }

    func signIn(_ id: String) {
        let t = ready(id), verifier = SpotifyTalk.web(Data((0..<48).map { _ in UInt8.random(in: 0...255) })), state = UUID().uuidString; problem = nil
        let s = ASWebAuthenticationSession(url: t.page(verifier: verifier, state: state), callbackURLScheme: "pagdandi") { u, _ in
            let q = u.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            func v(_ n: String) -> String? { q.first { $0.name == n }?.value }
            guard v("state") == state, let code = v("code") else { DispatchQueue.main.async { if u != nil { self.problem = "Spotify did not allow the sign-in." } }; return }
            Task { @MainActor in do { try await t.signIn(code: code, verifier: verifier); self.begin(id) } catch { self.problem = "Signing in to Spotify failed. Check the Client ID and try again." } }
        }
        s.presentationContextProvider = self; session = s; s.start()
    }
    func signOut() { end(); Secret.set("spotify", nil); signedIn = false; talk = nil; song = nil; onSong(nil) }

    /// Asks every five seconds. Spotify offers no way to be told.
    func begin(_ id: String) {
        guard loop == nil, !id.isEmpty, signedIn || Secret.get("spotify") != nil else { return }
        let t = ready(id)
        loop = Task { @MainActor in while !Task.isCancelled { let wait = await self.read(t); try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000) } }
    }
    func end() { loop?.cancel(); loop = nil }

    @discardableResult @MainActor private func read(_ t: SpotifyTalk) async -> Int {
        do { let s = try await t.song(); if s != song { song = s; onSong(s) }; problem = nil; return 5 }
        catch SpotifyTalk.Trouble.busy(let n) { return n }
        catch SpotifyTalk.Trouble.signedOut { problem = "Sign in to Spotify again."; end(); return 60 }
        catch { return 15 } // no signal; the last song stays
    }
    private func act(_ f: @escaping (SpotifyTalk) async throws -> Void) {
        guard let t = talk else { return }
        Task { @MainActor in
            do { try await f(t) } catch SpotifyTalk.Trouble.needsPremium { problem = "Spotify only lets Premium accounts change songs from another app." } catch {}
            try? await Task.sleep(nanoseconds: 600_000_000); await read(t)
        }
    }
    func next() { act { try await $0.next() } }
    func previous() { act { try await $0.previous() } }
    func playPause() { let on = !(song?.playing ?? false); act { try await $0.play(on) } }
}
