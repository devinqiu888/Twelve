import CryptoKit
import Foundation

struct AlbumComponent: Codable, Equatable {
    let filename: String
    let size: Int
    let sha256: String
    var keyID: String? = nil

    static func describe(_ file: URL) throws -> Self {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        var size = 0
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
            size += data.count
        }
        return Self(filename: file.lastPathComponent, size: size, sha256: hash.finalize().hex)
    }
}

struct AlbumHTTPError: LocalizedError {
    let status: Int
    let errorDescription: String?
    var code: String? = nil

    var accessMayHaveChanged: Bool {
        ["MEDIA_PERMISSION", "MEMBERSHIP_CHANGED", "ALBUM_NOT_FOUND", "ROLE_CHANGED", "ROLE_REQUIRED", "OWNER_REQUIRED"].contains(code)
    }
}

struct TwelveAPI {
    let server: AlbumServer
    var transfers: URL { server.transfers }

    struct Token: Decodable { let token: String }
    struct Link: Decodable { let url: URL }
    struct Empty: Decodable {}
    struct AlbumDTO: Decodable {
        let id: String
        let title: String
        let shared: Bool
        let assistant: Bool?
        let access: String?
        let handoffID: String?
        let pendingCount: Int?
        let mediaVersion: String?
        let keyID: String?
        let created: Double
        let revision: Int?
        let canDeletePhotos: Bool?
        let membershipETag: String?
        func album() throws -> Album {
            guard UUID(uuidString: id) != nil else { throw URLError(.cannotParseResponse) }
            return Album(id: .init(zone: id, owner: "", shared: shared, cloudStorage: true),
                  title: title, created: Date(timeIntervalSince1970: created / 1000), pendingCount: pendingCount, mediaVersion: mediaVersion, access: access, assistant: assistant, handoffID: handoffID, keyID: keyID, revision: revision, canDeletePhotos: canDeletePhotos,
                  membershipETag: membershipETag)
        }
    }
    struct MediaDTO: Decodable {
        let id: String
        let kind: MediaKind
        let added: Double
        let components: [String: AlbumComponent]
        func item() throws -> AlbumItem {
            guard UUID(uuidString: id) != nil, let original = components["original"], kind != .livePhoto || components["paired"] != nil else {
                throw AlbumError.invalidMedia
            }
            return AlbumItem(id: id, kind: kind, filename: original.filename,
                             added: Date(timeIntervalSince1970: added/1000), components: components)
        }
    }

    static func check(_ response: URLResponse, data: Data = Data()) throws {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            let json = try? JSONDecoder().decode([String:String].self, from: data)
            throw AlbumHTTPError(status: http.statusCode, errorDescription: json?["error"] ?? L10n.text("相册请求失败（%1$@）", String(describing: http.statusCode)), code: json?["code"])
        }
    }

    func call<T: Decodable>(_ type: T.Type, _ path: String, method: String = "GET",
                            body: Data? = nil, after: String? = nil, downloadAccount: String? = nil, headers: [String: String] = [:]) async throws -> T {
        var url = path.isEmpty ? server.api : server.api.appendingPathComponent(path)
        if let after { url.append(queryItems: [URLQueryItem(name: "after", value: after)]) }
        let key = try await authorization(downloadAccount: downloadAccount)
        var request = Self.request(url, token: key, method: method)
        let pass = NASConnectionPass(server: server)
        let connection = pass.token()
        request.setValue(connection, forHTTPHeaderField: "X-Twelve-Connection")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data,response) = try await AlbumHTTP.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        let denied = [401,403].contains(status ?? 0) ? try? JSONDecoder().decode([String:String].self, from: data)["code"] : nil
        if server.authentication == nil, server.id == AlbumServer.hosted.id, denied == "LOGIN_REQUIRED" {
            await MainActor.run { NotificationCenter.default.post(name: .albumLoginRequired, object: server.id) }
        } else if server.authentication != nil, status == 401 || denied == "ADMISSION_REQUIRED" {
            AlbumAccountService(server: server).requestLogin(rejected: key)
        }
        do { try Self.check(response, data: data) }
        catch let error as AlbumHTTPError {
            if path != "admission", server.authentication == nil, error.code == "ADMISSION_REQUIRED" {
                await MainActor.run { NotificationCenter.default.post(name: .deviceAdmissionRequired, object: server.id) }
            }
            if error.code == "CONNECTION_REQUIRED" { await pass.rejected(connection) }
            throw error
        }
        if server.installationProof == 1, server.authentication != nil,
           let album = path.split(separator: "/").first.map(String.init), UUID(uuidString: album) != nil,
           let grant = AlbumAccountService(server: server).stored(), grant.token == key,
           let scope = try? AlbumAccountService(server: server).cacheAccount(for: grant) {
            Task { await AlbumDeviceIdentity.shared.reportAccess(server: server, album: album, scope: scope, token: key) }
        }
        return try JSONDecoder().decode(type, from: data)
    }

    func authorization(downloadAccount: String? = nil) async throws -> String {
        if server.authentication != nil {
            let accounts = AlbumAccountService(server: server)
            let grant = try accounts.requireGrant()
            if let downloadAccount, try accounts.cacheAccount(for: grant) != downloadAccount { throw CancellationError() }
            return grant.token
        }
        return try await AlbumDeviceIdentity.shared.credential(for: server.identityScope)
    }

    static func request(_ url: URL, token: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    struct DeletionReceipt: Decodable, Equatable {
        let albumID: String
        let revision: Int
        let state: String
        let photoID: String?
        let memberID: String?
    }

    func delete(_ action: AlbumDestructiveAction, album: Album.ID, key: UUID,
                account: String? = nil) async throws -> DeletionReceipt {
        var headers = ["Idempotency-Key": key.uuidString]
        if let condition = action.condition { headers["If-Match"] = condition }
        let receipt = try await call(DeletionReceipt.self, album.zone + action.path, method: "DELETE",
                                     downloadAccount: account, headers: headers)
        guard receipt.albumID == album.zone, receipt.revision > 0, receipt.state == action.state,
              receipt.photoID == action.photoID,
              action.condition == nil ? receipt.memberID == nil : receipt.memberID?.isEmpty == false else {
            throw URLError(.cannotParseResponse)
        }
        return receipt
    }

    func albums() async throws -> [Album] {
        try await call([AlbumDTO].self, "").map {
            if server.isHosted || $0.keyID != nil { try verifyPolicy($0.id,$0.keyID) }
            return try $0.album()
        }
    }
    func create(_ title: String, mode: AlbumJoinMode = .approval, encrypted: Bool = false) async throws -> Album {
        if mode == .approval {
            // Older instances ignore joinMode and would create an open-link album.
            do { _ = try await myApplications() }
            catch let error as AlbumHTTPError where error.status == 404 {
                throw AlbumHTTPError(status: 426, errorDescription: L10n.text("此服务需要升级才能使用加入审批。"))
            }
        }
        let zone = UUID().uuidString
        var fields = ["id":zone,"title":title,"joinMode":mode.rawValue]
        if encrypted {
            guard server.isHosted else { throw AlbumKeyError.invalid }
            fields["keyID"] = try prepareKey(zone)
            try verifyPolicy(zone,fields["keyID"])
        }
        let result = try await call(AlbumDTO.self, encrypted ? "encrypted" : "", method:"POST",body:JSONEncoder().encode(fields))
        guard result.id == zone, result.keyID == fields["keyID"] else { throw AlbumKeyError.mismatch }
        return try result.album()
    }
    func join(_ url: URL) async throws -> Album {
        guard let code = server.invitationCode(url) else { throw AlbumServer.Problem.invitation }
        let body = try JSONEncoder().encode(["invitation": code])
        let result = try await call(AlbumDTO.self, "join", method: "POST", body: body)
        if server.isHosted || result.keyID != nil { try verifyPolicy(result.id, result.keyID) }
        return try result.album()
    }
    func invite(_ id: Album.ID, reset: Bool = false) async throws -> URL {
        let url = try await call(Link.self, id.zone + "/invite", method: reset ? "POST" : "GET").url
        guard server.invitationCode(url) != nil else { throw AlbumServer.Problem.invitation }
        return url
    }
    private struct Page: Decodable { let items: [MediaDTO]; let after: String? }

    func cover(_ id: Album.ID) async throws -> AlbumItem? {
        var after: String?
        repeat {
            try Task.checkCancellation()
            let page = try await call(Page.self, id.zone + "/items", after: after)
            if let preview = page.items.filter({ $0.components["thumbnail"] != nil }).max(by: { $0.added < $1.added }) {
                return try preview.item()
            }
            after = page.after
        } while after != nil
        return nil
    }

    func items(_ id: Album.ID) async throws -> [AlbumItem] {
        var after: String?
        var result: [AlbumItem] = []
        repeat {
            let page = try await call(Page.self, id.zone + "/items", after: after)
            result += try page.items.map { try $0.item() }
            after = page.after
        } while after != nil
        return result.sorted { $0.added > $1.added }
    }
}
