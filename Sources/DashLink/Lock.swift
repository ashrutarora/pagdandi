import DashCore
import Foundation
import Security

public enum DashKey {
    /// Locks the session key with the dash's own public key (RSA, PKCS#1 v1.5), using Apple's code.
    public static func lock(_ message: Bytes, _ modulus: Bytes, _ exponent: Bytes) -> Bytes? {
        func number(_ b: Bytes) -> Bytes { let t = Bytes(b.drop { $0 == 0 }); return wrap(2, (t.first ?? 0) > 127 ? [0] + t : t) }
        func wrap(_ tag: UInt8, _ b: Bytes) -> Bytes {
            b.count < 128 ? [tag, UInt8(b.count)] + b : b.count < 256 ? [tag, 0x81, UInt8(b.count)] + b : [tag, 0x82, UInt8(b.count >> 8), UInt8(b.count & 255)] + b
        }
        let der = Data(wrap(0x30, number(modulus) + number(exponent)))
        let about = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let key = SecKeyCreateWithData(der as CFData, about, nil),
              let out = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, Data(message) as CFData, nil) else { return nil }
        return Bytes(out as Data)
    }

    public static func random(_ n: Int) -> Bytes {
        var b = Bytes(repeating: 0, count: n)
        precondition(SecRandomCopyBytes(kSecRandomDefault, n, &b) == errSecSuccess)
        return b
    }
}
