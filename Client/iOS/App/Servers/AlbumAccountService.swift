import CryptoKit
import Foundation
import Security

extension Notification.Name {
    static let albumLoginRequired = Self("Twelve.loginRequired")
}

struct AlbumAccountService {
    struct Grant: Codable {
        let token: String
        let member: String
        let expiresAt: TimeInterval
        var current: Bool { expiresAt > Date.now.timeIntervalSince1970 }
    }

    let server: AlbumServer

    func cacheAccount() throws -> String {
        try cacheAccount(for: requireGrant())
    }

    func cacheAccount(for grant: Grant) throws -> String {
        let scope = [server.id, server.authenticationBaseURL?.absoluteString ?? "", grant.member]
        return SHA256.hash(data: try JSONEncoder().encode(scope)).hex
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "friendalbum.nas-session.v1",
         kSecAttrAccount as String: server.id + "|" + (server.authenticationBaseURL?.absoluteString ?? "")]
    }

    func stored() -> Grant? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Grant.self, from: data)
    }

    func requireGrant() throws -> Grant {
        if let grant = stored(), grant.current { return grant }
        requestLogin()
        throw AlbumHTTPError(status: 401, errorDescription: L10n.text("请重新登录此相册服务"))
    }

    func requestLogin(rejected token: String? = nil) {
        Task { @MainActor in
            let grant = stored()
            if let token {
                guard grant?.token == token else { return }
                try? forget()
            } else if grant?.current == true { return }
            NotificationCenter.default.post(name: .albumLoginRequired, object: server.id)
        }
    }

    func forget() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    func save(_ grant: Grant) throws {
        let data = try JSONEncoder().encode(grant)
        let changes = [kSecValueData as String: data] as CFDictionary
        var status = SecItemUpdate(query as CFDictionary, changes)
        if status == errSecItemNotFound {
            var item = query
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    private func post<T: Decodable>(_ path: String, _ body: [String: String], bearer: String? = nil,
                                      as type: T.Type) async throws -> T {
        guard let base = server.authenticationBaseURL else { throw AlbumServer.Problem.incompatible }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await AlbumHTTP.session.data(for: request)
        try TwelveAPI.check(response, data: data)
        return try JSONDecoder().decode(type, from: data)
    }

    static let loginCodeHelp = L10n.text("管理员为你创建自建服务账号时，会私下发给你一串以 fac_ 开头的登录码。请完整粘贴并妥善保管。")

    func accepts(code: String) -> Bool {
        server.authentication == .personal && code.trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: "^fac_[a-f0-9]{64}$", options: .regularExpression) != nil
    }

    func adminProof(scope: String, code: String) async throws -> String {
        guard accepts(code: code) else { throw AlbumServer.Problem.incompatible }
        struct Response: Decodable { let proof: String }
        return try await post("api/auth/friend-album/admin-proof", ["audience": server.id, "scope": scope], bearer: code, as: Response.self).proof
    }

    func signIn(code: String) async throws -> Grant {
        guard accepts(code: code) else { throw AlbumServer.Problem.incompatible }
        return try await exchange(login: code)
    }

    func exchange(login: String) async throws -> Grant {
        let grant = try await post("api/auth/friend-album/session", ["audience": server.id], bearer: login, as: Grant.self)
        guard grant.current, grant.member.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
              grant.token.range(of: "^fa1[.][0-9a-f]{64}$", options: .regularExpression) != nil else {
            throw URLError(.cannotParseResponse)
        }
        return grant
    }

}
