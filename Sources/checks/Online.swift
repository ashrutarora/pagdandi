import DashCore
import Foundation
import PagdandiApp
import Roads

private func wait(_ f: @escaping () async -> Void) { let s = DispatchSemaphore(value: 0); Task.detached { await f(); s.signal() }; s.wait() }

/// Spotify, against a pretend server.
func spotify() {
    // The example from RFC 7636, appendix B.
    check(SpotifyTalk.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "sign-in challenge")
    final class Server: @unchecked Sendable { var asked: [URLRequest] = [], replies: [(String, Int, Int)] = [], kept: [String?] = [], clock = Date(timeIntervalSince1970: 0) }
    let v = Server(), t = SpotifyTalk(id: "id", refresh: "old", send: { r in v.asked.append(r); let a = v.replies.removeFirst(); return (Data(a.0.utf8), a.1, a.2) }, now: { v.clock }, keep: { v.kept.append($0) })
    let page = URLComponents(url: t.page(verifier: "abc", state: "s"), resolvingAgainstBaseURL: false)!.queryItems!.reduce(into: [String: String]()) { $0[$1.name] = $1.value }
    check(page["redirect_uri"] == "pagdandi://spotify" && page["code_challenge_method"] == "S256" && page["client_id"] == "id", "sign-in page")
    let token = #"{"access_token":"A","token_type":"Bearer","expires_in":3600,"refresh_token":"new"}"#, plain = #"{"access_token":"B","token_type":"Bearer","expires_in":3600}"#
    let song = #"{"is_playing":true,"item":{"name":"Kun Faya Kun","album":{"name":"Rockstar"},"artists":[{"name":"A. R. Rahman"},{"name":"Javed Ali"}]}}"#
    func body(_ i: Int) -> String { String(decoding: v.asked[i].httpBody ?? Data(), as: UTF8.self) }
    wait {
        v.replies = [(token, 200, 0), (song, 200, 0)]; let s = try? await t.song()
        check(s == .init(title: "Kun Faya Kun", album: "Rockstar", artist: "A. R. Rahman, Javed Ali", playing: true), "reads the song", "\(String(describing: s))")
        check(body(0).contains("refresh_token=old") && v.kept == ["new"] && v.asked[1].value(forHTTPHeaderField: "Authorization") == "Bearer A", "keeps the new sign-in")
        v.replies = [("", 204, 0)]; let none = try? await t.song(); check(none == .some(nil) && v.asked.count == 3, "nothing playing, no needless sign-in")
        v.clock += 3600; v.replies = [(plain, 200, 0), ("", 204, 0)]; try? await t.next()
        check(body(3).contains("refresh_token=new") && v.kept.count == 1 && v.asked[4].url!.path == "/v1/me/player/next" && v.asked[4].httpMethod == "POST", "renews after an hour and keeps the old sign-in when no new one comes")
        v.replies = [("", 401, 0), (plain, 200, 0), ("", 204, 0)]; try? await t.play(false); check(v.asked.last!.url!.path.hasSuffix("/pause") && v.asked.last!.httpMethod == "PUT", "renews when refused, then pauses")
        func trouble(_ r: (String, Int, Int)) async -> SpotifyTalk.Trouble? { v.replies = [r]; do { _ = try await t.song(); return nil } catch { return error as? SpotifyTalk.Trouble } }
        let a = await trouble(("", 429, 30)), b = await trouble(("", 403, 0)), c = await trouble(("", 500, 0)); check(a == .busy(30) && b == .needsPremium && c == .other(500), "asked to wait, needs Premium, and server trouble")
        v.clock += 7200; let d = await trouble((#"{"error":"invalid_grant"}"#, 400, 0)); check(d == .signedOut && v.kept.last! == nil, "signed out when the sign-in has ended")
    }
}

func traffic() {
    let d = Data(#"{"incidents":[{"type":"Feature","geometry":{"type":"LineString","coordinates":[[77.1,32.2],[77.11,32.21]]},"properties":{"id":"a","iconCategory":8,"delay":null,"events":[{"description":"Closed"}]}},{"type":"Feature","geometry":{"type":"LineString","coordinates":[[77.1,32.2],[77.11,32.21]]},"properties":{"id":"b","iconCategory":6,"delay":420,"events":[{"description":"Stationary traffic"}]}},{"type":"Feature","geometry":{"type":"LineString","coordinates":[[77.1,32.2],[77.11,32.21]]},"properties":{"id":"c","iconCategory":6,"delay":20}},{"type":"Feature","geometry":{"type":"Point","coordinates":[77.1,32.2]},"properties":{"id":"d","iconCategory":9}}]}"#.utf8)
    let i = Incident.read(d); check(i?.map(\.id) == ["a", "b"] && i?[0].closed == true && i?[1].delay == 420 && i?[0].line.first == Point(32.2, 77.1), "reads traffic, leaving out what does not matter"); check(Incident.read(Data("no".utf8)) == nil, "refuses a broken reply")
    let t = Track([Point(28.6, 77.2), Point(32.2, 77.2)])!, b = Incident.boxes(t, from: 0, to: t.length)
    check(b.count == 7 && b.allSatisfy { ($0.n - $0.s) * 111.2 * ($0.e - $0.w) * 111.2 * cos($0.s * .pi / 180) < 10_000 }, "traffic boxes are small enough", "\(b.count)")
}

/// Closes a piece of the best road, on real map data, and expects a way around it.
func detour(_ f: RoadFile) {
    let a = Point(28.6315, 77.2167), b = Point(28.5562, 77.1); guard let r = try? Router(f).route(a, b) else { return check(false, "across Delhi") }
    func piece(_ x: Double, _ y: Double) -> [Point] { stride(from: x, through: y, by: 20).map { r.track.at($0) } }
    let mid = r.metres / 2, shut = Incident(id: "x", line: piece(mid, mid + 600), closed: true, delay: 0, words: "")
    check(r.meets(shut, after: 0).map { abs($0 - mid - 300) < 60 } ?? false && r.meets(shut, after: mid + 1000) == nil, "sees a closure ahead, not behind")
    check(r.meets(Incident(id: "y", line: piece(mid, mid + 600).reversed(), closed: true, delay: 0, words: ""), after: 0) == nil, "ignores the other direction")
    guard let n = try? Router(f, live: Conditions([shut], on: f)).route(a, b) else { return check(false, "goes around a closure") }
    check(n.seconds >= r.seconds && n.meets(shut, after: 0) == nil && n.metres < r.metres * 2, "goes around a closure", "\(r.metres) \(n.metres)")
    let other = try? Router(f, live: Conditions([Incident(id: "z", line: piece(mid, mid + 600).reversed(), closed: true, delay: 0, words: "")], on: f)).route(a, b)
    check(other.map { abs($0.metres - r.metres) < 1 } ?? false, "a closure the other way changes nothing", "\(String(describing: other?.metres)) \(r.metres)")
    let jam = Incident(id: "j", line: piece(mid, mid + 600), closed: false, delay: 3600, words: ""), j = try? Router(f, live: Conditions([jam], on: f)).route(a, b)
    check(j.map { $0.seconds < r.seconds + 1800 && $0.meets(jam, after: 0) == nil } ?? false, "goes around an hour's jam", "\(String(describing: j?.seconds)) \(r.seconds)")
    let small = try? Router(f, live: Conditions([Incident(id: "s", line: piece(mid, mid + 600), closed: false, delay: 90, words: "")], on: f)).route(a, b)
    check(small.map { $0.seconds >= r.seconds && $0.seconds <= r.seconds + 200 } ?? false, "a small jam costs about its delay", "\(String(describing: small?.seconds)) \(r.seconds)")
}
