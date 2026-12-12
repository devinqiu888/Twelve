import CryptoKit
import Foundation
import Security

actor AlbumDeviceIdentity {
    static let shared = AlbumDeviceIdentity()
    private var cached: [String: String] = [:]
    private var reports: [String: Date] = [:]

    func reportAccess(server: AlbumServer, album: String, scope: String, token: String) async {
        let slot = scope + "/" + album
        let now = Date()
        if let next = reports[slot], next > now { return }
        reports = reports.filter { $0.value > now }
        reports[slot] = now.addingTimeInterval(60)
        do {
            // This Keychain slot is independent of the device-mode bearer and other accounts.
            let seed = try credential(for: "installation-signature:" + scope)
            let key = try P256.Signing.PrivateKey(rawRepresentation: Data(SHA256.hash(data: Data(seed.utf8))))
            let publicKey = key.publicKey.derRepresentation.base64EncodedString()
            let url = server.api.appendingPathComponent(album + "/installation")
            func post(_ fields: [String: String]) async throws -> Data {
                var request = PartyPicAPI.request(url, token: token, method: "POST")
                if server.connectionPassword == 1 {
                    request.setValue(NASConnectionPass(server: server).token(), forHTTPHeaderField: "X-PartyPic-Connection")
                }
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(fields)
                let (data, response) = try await AlbumHTTP.session.data(for: request)
                try PartyPicAPI.check(response, data: data)
                return data
            }
            struct Challenge: Decodable { let nonce: String }
            let data = try await post(["key": publicKey])
            let nonce = try JSONDecoder().decode(Challenge.self, from: data).nonce
            let signature = try key.signature(for: Data(nonce.utf8)).derRepresentation.base64EncodedString()
            _ = try await post(["key": publicKey, "signature": signature])
            reports[slot] = now.addingTimeInterval(600)
        } catch { /* Registration is optional and must not interrupt album access. */ }
    }

    func identifier(for scope: String) throws -> String {
        SHA256.hash(data: Data(try credential(for: scope).utf8)).hex
    }

    func credential(for scope: String) throws -> String {
        if let value = cached[scope] { return value }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.example.partypic") + ".device",
            kSecAttrAccount as String: scope
        ]
        var item: CFTypeRef?
        var read = query
        read[kSecReturnData as String] = true
        let status = SecItemCopyMatching(read as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) {
            cached[scope] = value
            return value
        }
        guard status == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        var bytes = [UInt8](repeating: 0, count: 32)
        let random = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard random == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(random)) }
        let value = bytes.hex
        var attributes = query
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attributes[kSecValueData as String] = Data(value.utf8)
        let added = SecItemAdd(attributes as CFDictionary, nil)
        guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
        cached[scope] = value
        return value
    }
}

extension Sequence where Element == UInt8 {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
