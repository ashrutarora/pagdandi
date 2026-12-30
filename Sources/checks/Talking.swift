import DashCore
import DashLink
import Foundation
import Security

/// A pretend dash that follows the written notes. It is not a bike.
final class FakeDash {
    let wifi: String, key: SecKey, modulus: Bytes, exponent: Bytes
    var seen: [Field] = [], paired = false, starts = 0, cardsBefore = 0
    init(_ wifi: String) {
        self.wifi = wifi
        key = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 1024] as CFDictionary, nil)!
        // PKCS#1: 30 81 89 02 81 81 00 <128 bytes> 02 03 01 00 01
        let der = Bytes(SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data)
        modulus = Bytes(der[7..<135]); exponent = Bytes(der.suffix(3))
    }
    func say(_ f: Field...) -> Bytes { let b = Packet.build(f); let n = 8 + b.count - 17; return [UInt8(n >> 8), UInt8(n & 255), 0, UInt8(f.count), 0, 0, 0, 0] + b[17...] }
    func hear(_ b: Bytes) -> [Bytes] {
        let f = Packet.parse([0, 0, 0, 255, 0, 0, 0, 0] + b[17...])
        check(b.get16(0) == b.count && [f.count, f.count + 1].contains(b.get16(2)) && f.reduce(17) { $0 + 4 + $1.value.count } == b.count, "message is well formed"); seen += f; var out: [Bytes] = []
        for x in f {
            switch (x.type, x.sub) {
            case (8, 4): out += [say(Field(7, 0, modulus)), say(Field(7, 3, exponent))]
            case (8, 0):
                let m = SecKeyCreateDecryptedData(key, .rsaEncryptionPKCS1, Data(x.value) as CFData, nil).map { Bytes($0 as Data) } ?? []
                paired = m.count == wifi.utf8.count + 32 && Bytes(m.prefix(wifi.utf8.count)) == Bytes(wifi.utf8); out.append(say(Field(7, 1, paired ? 1 : 0)))
            case (5, 1): if paired, starts == 0 { cardsBefore += 1 }
            case (6, 0x80): if x.value == [0x0B] { starts += 1 }
            default: break
            }
        }
        return out
    }
}

func talking() {
    func make(_ wifi: String) -> Conversation { Conversation(wifi: wifi, phone: "iPhone", lock: DashKey.lock, random: DashKey.random, clock: { WallClock(hour: 9, minute: 5, second: 0) }) }
    func run(_ c: Conversation, _ d: FakeDash?, _ from: Int, _ to: Int, talk: Bool = true) {
        var out = from == 0 ? c.start(0) : []
        for t in stride(from: from, through: to, by: 50) {
            let back = out.flatMap { d?.hear($0) ?? [] }; out = back.flatMap { c.heard($0, t) } + c.due(t)
            if talk, let d, t % 1000 == 0 { _ = c.heard(d.say(Field(1, 1, 0)), t) }
        }
    }
    let d = FakeDash("RE_AB12_260101"), c = make("RE_AB12_260101"); run(c, d, 0, 4000)
    check(c.state == .showing && d.paired && d.starts == 1 && d.cardsBefore == 4, "pairs and opens the picture", "\(c.state) \(d.starts) \(d.cardsBefore)")
    d.seen = []; c.caller = "Maa"; run(c, d, 4050, 14_000)
    let pics = d.seen.filter { $0.type == 5 && $0.sub == 0x56 }.count, cards = d.seen.filter { $0.type == 5 && $0.sub == 1 }.count
    check((38...41).contains(pics) && (9...11).contains(cards) && d.starts == 1, "keeps the picture open", "\(pics) \(cards)")
    c.caller = nil; d.seen = []; run(c, d, 14_050, 17_000); check(d.seen.filter { $0.type == 5 && $0.sub == 0x22 }.map(\.value) == [[0]], "caller is cleared once")
    var got: [Conversation.Stick] = []; c.onStick = { got.append($0) }
    check(c.heard(d.say(Field(9, 6, 0x55)), 17_000).first?[18] == 0x11 && c.heard(d.say(Field(9, 4, 0x55)), 17_000).first?[18] == 0x12, "answers each frame")
    check(c.heard(d.say(Field(9, 0, 0x14)), 17_000).first?.last == 0x14 && c.heard(d.say(Field(9, 0, 0x77)), 17_000).count == 1 && got == [.left], "answers the joystick")
    check(c.stop().count == 2 && c.state == .idle, "ends cleanly")
    let w = make("RE_WRONG"); run(w, FakeDash("RE_AB12_260101"), 0, 5000); check(w.problem == .refused, "wrong Wi-Fi name")
    let n = make("RE_X"); run(n, nil, 0, 16_000); check(n.problem == .noAnswer, "no dash")
    let q = make("RE_X"), qd = FakeDash("RE_X"); run(q, qd, 0, 4000); run(q, qd, 4050, 16_000, talk: false); check(q.problem == .wentQuiet, "bike switched off")
}
