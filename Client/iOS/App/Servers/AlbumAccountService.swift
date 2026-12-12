import CryptoKit
import Foundation
import Security

extension Notification.Name {
    static let albumLoginRequired = Self("PartyPic.loginRequired")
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
        throw AlbumHTTPError(status: 401, errorDescription: "请重新登录此相册服务")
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
        try PartyPicAPI.check(response, data: data)
        return try JSONDecoder().decode(type, from: data)
    }

    static func validPhone(_ phone: String) -> Bool {
        phone.range(of: #"^\+[1-9]\d{6,14}$"#, options: .regularExpression) != nil
    }

    func accepts(phone: String, code: String) -> Bool {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        switch server.authentication {
        case .feedMeBro:
            return Self.validPhone(phone) && code.range(of: "^[0-9]{6}$", options: .regularExpression) != nil
        case .personal:
            return code.range(of: "^fac_[a-f0-9]{64}$", options: .regularExpression) != nil
        case nil:
            return false
        }
    }

    func sendCode(phone: String) async throws {
        guard server.authentication == .feedMeBro else { throw AlbumServer.Problem.incompatible }
        struct Result: Decodable { let success: Bool }
        let response = try await post("api/auth/phone/send-code", ["phoneNumber": phone], as: Result.self)
        guard response.success else { throw URLError(.badServerResponse) }
    }

    private func loginCredential(phone: String, code: String) async throws -> String {
        let login: String
        switch server.authentication {
        case .feedMeBro:
            struct Login: Decodable { let token: String }
            login = try await post("api/auth/phone/verify", ["phoneNumber": phone, "code": code], as: Login.self).token
        case .personal: login = code
        case nil: throw AlbumServer.Problem.incompatible
        }
        return login
    }

    func federatedLogin(_ provider: String, token: String, nonce: String? = nil) async throws -> String {
        guard server.authentication == .feedMeBro,
              server.authenticationBaseURL?.absoluteString == "https://api.example.com",
              ["apple","google"].contains(provider) else { throw AlbumServer.Problem.incompatible }
        struct Login: Decodable { let token: String }
        var body = provider == "apple" ? ["identityToken": token] : ["id_token": token]
        body["nonce"] = nonce
        return try await post("api/auth/friend-album/login/" + provider, body, as: Login.self).token
    }

    func adminProof(scope: String, phone: String, code: String, federated: String? = nil) async throws -> String {
        struct Response: Decodable { let proof: String }
        let login: String
        if let federated { login = federated } else { login = try await loginCredential(phone: phone, code: code) }
        return try await post("api/auth/friend-album/admin-proof", ["audience": server.id, "scope": scope], bearer: login, as: Response.self).proof
    }

    func signIn(phone: String, code: String) async throws -> Grant {
        let login = try await loginCredential(phone: phone, code: code)
        return try await exchange(login: login)
    }

    func exchange(login: String) async throws -> Grant {
        let grant = try await post("api/auth/friend-album/session", ["audience": server.id], bearer: login, as: Grant.self)
        guard grant.current, grant.member.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
              grant.token.range(of: "^fa1[.][0-9a-f]{64}$", options: .regularExpression) != nil else {
            throw URLError(.cannotParseResponse)
        }
        return grant
    }

    func admit(_ grant: Grant, code: String) async throws {
        guard server.admission == "invite-50" else { return }
        var request = URLRequest(url: server.api.appendingPathComponent("admission"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + grant.token, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(["code": code.trimmingCharacters(in: .whitespacesAndNewlines)])
        let (data, response) = try await AlbumHTTP.session.data(for: request)
        try PartyPicAPI.check(response, data: data)
    }
}
