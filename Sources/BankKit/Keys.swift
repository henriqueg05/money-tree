import BankShared
import Foundation
import Security

/// The application's RSA key and the tokens signed with it.
enum BankKey {
    static let unreadable = BankFailure(code: .badKey, message: "This is not a private key file Money Tree can use.")

    /// The PKCS#1 bytes of a PEM file, which may be PKCS#8 (what browsers export) or PKCS#1.
    static func pkcs1(pem: Data) throws -> Data {
        guard pem.count < 100_000, let text = String(data: pem, encoding: .utf8) else { throw unreadable }
        for label in ["PRIVATE KEY", "RSA PRIVATE KEY"] {
            guard let begin = text.range(of: "-----BEGIN \(label)-----"),
                  let end = text.range(of: "-----END \(label)-----", range: begin.upperBound..<text.endIndex)
            else { continue }
            let body = text[begin.upperBound..<end.lowerBound].filter { !$0.isWhitespace }
            guard let der = Data(base64Encoded: String(body)) else { throw unreadable }
            if label == "RSA PRIVATE KEY" { return der }
            return try unwrap(pkcs8: der)
        }
        throw unreadable
    }

    /// SEQUENCE { version, SEQUENCE { rsaEncryption, NULL }, OCTET STRING { PKCS#1 } }
    private static func unwrap(pkcs8: Data) throws -> Data {
        var file = DER(bytes: [UInt8](pkcs8))
        var inner = DER(bytes: try file.value(tag: 0x30))
        _ = try inner.value(tag: 0x02)
        let algorithm = try inner.value(tag: 0x30)
        let rsa: [UInt8] = [0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]
        guard algorithm.starts(with: rsa) else { throw unreadable }
        return Data(try inner.value(tag: 0x04))
    }

    private struct DER {
        let bytes: [UInt8]
        var at = 0

        mutating func value(tag: UInt8) throws -> [UInt8] {
            guard at + 2 <= bytes.count, bytes[at] == tag else { throw BankKey.unreadable }
            var length = Int(bytes[at + 1])
            at += 2
            if length & 0x80 != 0 {
                let count = length & 0x7F
                guard count >= 1, count <= 3, at + count <= bytes.count else { throw BankKey.unreadable }
                length = bytes[at..<at + count].reduce(0) { $0 << 8 | Int($1) }
                at += count
            }
            guard at + length <= bytes.count else { throw BankKey.unreadable }
            defer { at += length }
            return Array(bytes[at..<at + length])
        }
    }

    static func sign(_ message: Data, key: Data) throws -> Data {
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary
        guard let secKey = SecKeyCreateWithData(key as CFData, attributes, nil),
              let signature = SecKeyCreateSignature(secKey, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, nil)
        else { throw unreadable }
        return signature as Data
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// A token for one request, good for 5 minutes.
    static func token(applicationID: String, key: Data, now: Date) throws -> String {
        let issued = Int(now.timeIntervalSince1970)
        let header: [String: Any] = ["typ": "JWT", "alg": "RS256", "kid": applicationID]
        let body: [String: Any] = ["iss": "enablebanking.com", "aud": "api.enablebanking.com",
                                   "iat": issued, "exp": issued + 300]
        let head = try JSONSerialization.data(withJSONObject: header, options: .sortedKeys)
        let claims = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        let signed = base64URL(head) + "." + base64URL(claims)
        return signed + "." + base64URL(try sign(Data(signed.utf8), key: key))
    }
}
