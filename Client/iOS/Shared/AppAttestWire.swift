import CryptoKit
import Foundation

enum AppAttestWire {
    static let confirmationBody = Data("{}".utf8)

    struct Challenge: Codable {
        let challenge: String
        let expires: Double
        let instance: String
        let member: String

        var isLive: Bool { expires > Date().timeIntervalSince1970 * 1000 }

    }

    static func isHexDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func json(_ object: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    static func hash(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    static func shaHex(_ data: Data) -> String { hex(hash(data)) }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func clientDataHash(_ challenge: Challenge, purpose: String, keyID: String, body: Data? = nil) throws -> Data {
        let bodyHash: Any = body.map { shaHex($0) } as Any? ?? NSNull()
        let fields: [Any] = ["Twelve/AppAttest/v1", challenge.instance, purpose, challenge.member,
                             keyID, challenge.challenge, bodyHash]
        return hash(Data(try json(fields).utf8))
    }
}
