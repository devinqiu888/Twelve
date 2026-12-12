import CryptoKit
import Foundation

struct AlbumServer: Codable, Identifiable, Equatable {
    var name: String
    let api: URL
    let transfers: URL
    let invitations: URL
    let storage: String
    enum Authentication: String, Codable { case feedMeBro = "feedmebro-v1", personal = "album-account-v1" }
    var authentication: Authentication?
    var authenticationBaseURL: URL?
    var installationProof: Int?
    var connectionPassword: Int?
    var admission: String?
    var capabilities: Capabilities?
    var deviceAdmissionCode: String?
    var deviceAdmissionPolicy: String?

    struct Capabilities: Codable, Equatable {
        var dissolveAlbum: Bool?
        var deletePhoto: Bool?
        var leaveAlbum: Bool?
    }

    var id: String { api.absoluteString }
    var isHosted: Bool { api == Self.hosted.api }
    var supportsShortDeviceAdmission: Bool {
        isHosted && authentication == nil && deviceAdmissionCode == "short-v2" && deviceAdmissionPolicy == "short-only"
    }
    var withoutDeviceAdmissionPolicy: Self {
        var server = self
        server.deviceAdmissionCode = nil
        server.deviceAdmissionPolicy = nil
        return server
    }

    var connectionLabel: String { isHosted ? L10n.text("拾贰 官方服务") : api.absoluteString }
    var identityScope: String {
        // Preserve the old domain's Keychain slot; the new service must not reuse its bearer.
        id == "https://cloudstorage-auth.example.com/friend-albums" ? "installation" : SHA256.hash(data: Data(id.utf8)).hex
    }

    static let hosted = AlbumServer(name: L10n.text("拾贰"), api: URL(string: "https://twelve.example.com/friend-albums")!,
                                    transfers: URL(string: "https://twelve-files.example.com/friend-albums")!,
                                    invitations: URL(string: "https://twelve.example.com/a")!, storage: "Cloudflare R2")

    enum Problem: String, LocalizedError {
        case address = "请输入 HTTPS 服务地址，例如 https://albums.example.com。"
        case incompatible = "此地址没有提供兼容的 Twelve v1 服务。请核对部署地址。"
        case transfers = "未能验证文件传输服务，请检查实例公布的传输地址。"
        case invitation = "此邀请属于另一个服务。请连接发出邀请的实例后再加入。"
        var errorDescription: String? { L10n.text(rawValue) }
    }

    /// Allow URL paths so a single host can serve multiple independent deployments.
    static func baseURL(_ text: String, defaultPath: String = "") throws -> URL {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: input), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, !input.contains("\\"), !parts.percentEncodedPath.contains("%"),
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !parts.path.contains("//") else { throw Problem.address }
        let domain = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !["icloud.com", "icloud.com.cn"].contains(where: { domain == $0 || domain.hasSuffix("." + $0) }) else { throw Problem.address }
        parts.scheme = "https"
        parts.host = host.lowercased()
        if parts.port == 443 { parts.port = nil }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        if parts.path.isEmpty { parts.path = defaultPath }
        guard let url = parts.url else { throw Problem.address }
        return url
    }

    func invitationCode(_ url: URL) -> String? {
        guard let incoming = try? Self.baseURL(url.absoluteString),
              incoming.deletingLastPathComponent().absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == invitations.absoluteString,
              UUID(uuidString: incoming.lastPathComponent) != nil else { return nil }
        return incoming.lastPathComponent
    }

    func matchesInvitation(_ url: URL, apiHint: URL? = nil) -> Bool {
        guard apiHint == nil || apiHint == api, invitationCode(url) != nil else { return false }
        return isHosted || Self.hosted.invitationCode(url) == nil
    }

    static func webInvitation(from link: URL) -> URL? {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme == "friendalbum", parts.host == "join", parts.path.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let query = parts.queryItems, query.count == 1, query[0].name == "url",
              let input = query[0].value, let url = try? baseURL(input),
              url.deletingLastPathComponent().path == "/a", UUID(uuidString: url.lastPathComponent) != nil else { return nil }
        return url
    }

    static func setupAddress(from url: URL) -> URL? {
        if url.scheme?.lowercased() == "https" {
            guard let page = try? baseURL(url.absoluteString), page.lastPathComponent == "connect" else { return nil }
            return try? baseURL(page.deletingLastPathComponent().absoluteString, defaultPath: "/friend-albums")
        }
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "friendalbum", parts.host == "connect", parts.path.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let query = parts.queryItems, query.count == 1, query[0].name == "server",
              let address = query[0].value else { return nil }
        return try? baseURL(address, defaultPath: "/friend-albums")
    }

    private struct Directory: Decodable {
        let service: String
        let version: Int
        let name: String
        let transferBaseURL: String
        let invitationBaseURL: String
        let storage: String
        let authentication: Authentication?
        let authenticationBaseURL: String?
        let installationProof: Int?
        let connectionPassword: Int?
        let admission: String?
        let capabilities: Capabilities?
        let deviceAdmissionCode: String?
        let deviceAdmissionPolicy: String?
    }
    private struct TransferInfo: Decodable { let service: String; let version: Int }

    static func discover(_ address: String, officialCredential: String? = nil,
                         session: URLSession = AlbumHTTP.session) async throws -> Self {
        let api = try baseURL(address, defaultPath: "/friend-albums")
        func get<T: Decodable>(_ type: T.Type, _ base: URL, credential: String? = nil) async throws -> T {
            let url = base.appendingPathComponent("server-info")
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            if let credential {
                request.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization")
                request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
            }
            let (bytes, response) = try await session.data(for: request, delegate: AlbumHTTP())
            guard (response as? HTTPURLResponse)?.statusCode == 200, bytes.count <= 16384,
                  let result = try? JSONDecoder().decode(type, from: bytes) else { throw Problem.incompatible }
            return result
        }
        let credential: String?
        if api == hosted.api {
            if let officialCredential {
                credential = officialCredential
            } else {
                credential = try await AlbumDeviceIdentity.shared.credential(for: hosted.identityScope)
            }
        } else {
            credential = nil
        }
        let directory = try await get(Directory.self, api, credential: credential)
        let name = directory.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard directory.service == "friend-album", directory.version == 1, !name.isEmpty, name.count <= 80,
              !directory.storage.isEmpty, directory.storage.count <= 80 else { throw Problem.incompatible }
        let transferURL = try baseURL(directory.transferBaseURL)
        let inviteURL = try baseURL(directory.invitationBaseURL)
        let transfer: TransferInfo
        do { transfer = try await get(TransferInfo.self, transferURL) }
        catch { try Task.checkCancellation(); throw Problem.transfers }
        guard transfer.service == "friend-album-transfer", transfer.version == 1 else { throw Problem.transfers }
        var authURL: URL?
        let authentication = api == hosted.api ? nil : directory.authentication
        switch authentication {
        case .feedMeBro: throw Problem.incompatible
        case .personal:
            guard let base = directory.authenticationBaseURL,
                  let url = try? baseURL(base), url.path.isEmpty || url.path == "/" else { throw Problem.incompatible }
            authURL = url
        case nil: break
        }
        return Self(name: name, api: api, transfers: transferURL, invitations: inviteURL, storage: directory.storage,
                    authentication: authentication, authenticationBaseURL: authURL,
                    installationProof: directory.installationProof, connectionPassword: directory.connectionPassword, admission: directory.admission, capabilities: directory.capabilities,
                    deviceAdmissionCode: api == hosted.api ? directory.deviceAdmissionCode : nil,
                    deviceAdmissionPolicy: api == hosted.api ? directory.deviceAdmissionPolicy : nil)
    }
}

enum AlbumScanTarget: Equatable {
    case service(URL)
    case invitation(URL, api: URL?)
    case claim(AlbumInstancePair)

    init?(_ url: URL) {
        if let pair = AlbumInstancePair(url) { self = .claim(pair); return }
        if let api = AlbumServer.setupAddress(from: url) { self = .service(api); return }
        if let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
           parts.scheme == "friendalbum", parts.host == "join", parts.path.isEmpty,
           parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
           let query = parts.queryItems, query.count == 1 || query.count == 2,
           let raw = query.first(where: { $0.name == "url" })?.value,
           let invite = try? AlbumServer.baseURL(raw), UUID(uuidString: invite.lastPathComponent) != nil {
            if query.count == 2 {
                guard let hint = query.first(where: { $0.name == "server" })?.value,
                      let api = try? AlbumServer.baseURL(hint, defaultPath: "/friend-albums") else { return nil }
                self = .invitation(invite, api: api)
            } else { self = .invitation(invite, api: nil) }
            return
        }
        guard let web = try? AlbumServer.baseURL(url.absoluteString) else { return nil }
        if UUID(uuidString: web.lastPathComponent) != nil {
            self = .invitation(web, api: nil)
        } else if web.path.isEmpty || web.path == "/" || web.lastPathComponent == "friend-albums" {
            guard let api = try? AlbumServer.baseURL(web.absoluteString, defaultPath: "/friend-albums") else { return nil }
            self = .service(api)
        } else { return nil }
    }

    static func inferredAPI(for invite: URL) -> URL? {
        guard var parts = URLComponents(url: invite, resolvingAgainstBaseURL: false) else { return nil }
        let parent = invite.deletingLastPathComponent()
        let prefix = parent.lastPathComponent == "a" ? parent.deletingLastPathComponent().path : ""
        parts.path = (prefix == "/" ? "" : prefix) + "/friend-albums"
        return parts.url
    }

    static func invitationQR(_ invite: URL, server: AlbumServer) -> URL {
        guard server.invitationCode(invite) != nil, inferredAPI(for: invite) != server.api,
              var parts = URLComponents(string: "friendalbum://join") else { return invite }
        parts.queryItems = [.init(name: "url", value: invite.absoluteString), .init(name: "server", value: server.id)]
        return parts.url ?? invite
    }
}

struct AlbumInstancePair: Equatable {
    let server: URL
    let code: String

    init?(_ link: URL) {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme == "friendalbum", parts.host == "claim", parts.path.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let query = parts.queryItems, query.count == 2,
              let input = query.first(where: { $0.name == "server" })?.value,
              let server = try? AlbumServer.baseURL(input, defaultPath: "/friend-albums"),
              let code = query.first(where: { $0.name == "code" })?.value,
              code.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil else { return nil }
        self.server = server
        self.code = code
    }
}

/// All API/transfer requests stay on the explicitly selected deployment.
final class AlbumHTTP: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let received: (@Sendable (Int64) -> Void)?

    private let sent: (@Sendable (Int64) -> Void)?
    init(sent: @escaping @Sendable (Int64) -> Void) { self.sent = sent; self.received = nil }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        sent?(totalBytesSent)
    }

    init(received: (@Sendable (Int64) -> Void)? = nil) { self.received = received; self.sent = nil }

    private var observation: NSKeyValueObservation?

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        guard let received else { return }
        // Each observed download gets its own delegate and observation.
        observation = task.observe(\.countOfBytesReceived, options: [.new]) { progress, _ in
            guard let code = (progress.response as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else { return }
            received(progress.countOfBytesReceived)
        }
    }

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: AlbumHTTP(), delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
