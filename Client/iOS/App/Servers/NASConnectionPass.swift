import Foundation
import Security

extension Notification.Name {
    static let nasConnectionRequired = Self("PartyPic.NASConnectionRequired")
}

struct NASConnectionPass {
    let server: AlbumServer
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "partypic.nas.connection.v1",
         kSecAttrAccount as String: server.id]
    }
    func token() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    func connect(_ password: String) async throws {
        var request = URLRequest(url: server.api.appendingPathComponent("connection"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["password": password])
        let (data,response) = try await AlbumHTTP.session.data(for: request)
        try PartyPicAPI.check(response, data: data)
        let credential = try JSONDecoder().decode(PartyPicAPI.Token.self, from: data).token
        guard credential.range(of: #"^\d{13}\.[a-f0-9]{40}\.[a-f0-9]{64}$"#, options: .regularExpression) != nil else {
            throw URLError(.cannotParseResponse)
        }
        let fields: [String: Any] = [kSecValueData as String: Data(credential.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(fields){ _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
    @MainActor func rejected(_ previous: String?) {
        guard token() == previous else { return }
        SecItemDelete(query as CFDictionary)
        NotificationCenter.default.post(name: .nasConnectionRequired, object: server.id)
    }
}
