import Foundation

// The standalone discovery check never sends access reports or opens a NAS session.
struct TwelveAPI {
    static func request(_ url: URL, token: String, method: String) -> URLRequest { preconditionFailure() }
    static func check(_ response: URLResponse, data: Data) throws { preconditionFailure() }
}

struct NASConnectionPass {
    let server: AlbumServer
    func token() -> String? { preconditionFailure() }
}

private enum DiscoveryMember {
    static let allowed = String(repeating: "ab", count: 32)
    static let other = String(repeating: "cd", count: 32)
}

private final class DiscoveryFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { preconditionFailure() }
        let bearer = request.value(forHTTPHeaderField: "Authorization")
        let official = url.absoluteString == AlbumServer.hosted.id + "/server-info"
        if official {
            precondition(bearer == "Bearer " + DiscoveryMember.allowed || bearer == "Bearer " + DiscoveryMember.other)
            precondition(request.value(forHTTPHeaderField: "Cache-Control") == "no-store")
            precondition(request.cachePolicy == .reloadIgnoringLocalCacheData)
        } else {
            precondition(bearer == nil)
        }
        var payload: [String: Any]
        switch url.path {
        case "/friend-albums/server-info", "/incompatible/server-info":
            payload = ["service": "friend-album", "version": url.path.hasPrefix("/incompatible") ? 2 : 1,
                       "name": "Friends", "transferBaseURL": "https://files.example.net/media",
                       "invitationBaseURL": "https://example.net:8443/trips/invite/", "storage": "S3-compatible"]
            if official { payload["authentication"] = "feedmebro-v1" }
            if bearer == "Bearer " + DiscoveryMember.allowed || url.host == "other.example.net" {
                let omission = request.value(forHTTPHeaderField: "X-Discovery-Fixture")
                if omission != "code" { payload["deviceAdmissionCode"] = "short-v2" }
                if omission != "policy" { payload["deviceAdmissionPolicy"] = "short-only" }
            }
        case "/media/server-info":
            precondition(url.host == "files.example.net")
            payload = ["service": "friend-album-transfer", "version": 1]
        default: preconditionFailure("Unexpected discovery path")
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: payload))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct VerifyServerDiscovery {
    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DiscoveryFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let server = try await AlbumServer.discover("  https://ALBUMS.example.net:443/ ", session: session)
        precondition(server.id == "https://albums.example.net/friend-albums")
        precondition(server.storage == "S3-compatible")
        precondition(!server.supportsShortDeviceAdmission)
        let untrusted = try await AlbumServer.discover("https://other.example.net", officialCredential: DiscoveryMember.allowed, session: session)
        precondition(!untrusted.supportsShortDeviceAdmission &&
                     untrusted.deviceAdmissionCode == nil && untrusted.deviceAdmissionPolicy == nil)
        let official = try await AlbumServer.discover(AlbumServer.hosted.id, officialCredential: DiscoveryMember.allowed, session: session)
        precondition(official.authentication == nil && official.authenticationBaseURL == nil)
        precondition(official.supportsShortDeviceAdmission)
        precondition(!official.withoutDeviceAdmissionPolicy.supportsShortDeviceAdmission)
        let otherMember = try await AlbumServer.discover(
            AlbumServer.hosted.id, officialCredential: DiscoveryMember.other, session: session)
        precondition(!otherMember.supportsShortDeviceAdmission)
        let allowedAgain = try await AlbumServer.discover(
            AlbumServer.hosted.id, officialCredential: DiscoveryMember.allowed, session: session)
        precondition(allowedAgain.supportsShortDeviceAdmission)
        for omitted in ["code", "policy"] {
            let partialConfig = URLSessionConfiguration.ephemeral
            partialConfig.protocolClasses = [DiscoveryFixture.self]
            partialConfig.httpAdditionalHeaders = ["X-Discovery-Fixture": omitted]
            let partialSession = URLSession(configuration: partialConfig)
            defer { partialSession.invalidateAndCancel() }
            let partial = try await AlbumServer.discover(AlbumServer.hosted.id, officialCredential: DiscoveryMember.allowed, session: partialSession)
            precondition(!partial.supportsShortDeviceAdmission)
        }
        precondition(!AlbumServer.hosted.supportsShortDeviceAdmission)
        precondition(server.identityScope != AlbumServer.hosted.identityScope)
        let code = URL(string: "https://ALBUMS.example.net:443/friend-albums/connect")!
        let scanned = AlbumServer.setupAddress(from: code)!
        let scannedServer = try await AlbumServer.discover(scanned.absoluteString, session: session)
        precondition(scannedServer.id == server.id)
        let api = "https://nas.example.net:8443/shared/api"
        let secret = String(repeating: "ab", count: 16)
        var adminLink = URLComponents(string: "friendalbum://claim")!
        adminLink.queryItems = [.init(name: "server", value: api), .init(name: "code", value: secret)]
        let claimed = AlbumInstancePair(adminLink.url!)
        precondition(claimed?.server.absoluteString == api && claimed?.code == secret)
        precondition(AlbumServer.setupAddress(from: adminLink.url!) == nil)
        precondition(AlbumInstancePair(URL(string: api + "/connect")!) == nil)
        adminLink.queryItems?.append(.init(name: "code", value: secret))
        precondition(AlbumInstancePair(adminLink.url!) == nil)
        var setup = URLComponents(string: "friendalbum://connect")!
        setup.queryItems = [.init(name: "server", value: api)]
        precondition(AlbumServer.setupAddress(from: setup.url!)?.absoluteString == api)
        precondition(AlbumServer.setupAddress(from: URL(string: api + "/connect")!)?.absoluteString == api)
        for invalid in ["http://nas.example.net/connect", api + "/a/invitation", api + "/connect?token=1",
                        "https://user@nas.example.net/connect", setup.url!.absoluteString + "&other=1",
                        "friendalbum://connect?server=http://example.net", "friendalbum://connect?server=https://example.net#fragment"] {
            precondition(AlbumServer.setupAddress(from: URL(string: invalid)!) == nil)
        }
        let id = UUID().uuidString
        var handoff = URLComponents(string: "friendalbum://join")!
        let invite = URL(string: "https://nas.example.net:8443/a/" + id)!
        handoff.queryItems = [.init(name: "url", value: invite.absoluteString)]
        precondition(AlbumServer.webInvitation(from: handoff.url!) == invite)
        handoff.queryItems = [.init(name: "url", value: "http://nas.example.net/a/" + id)]
        precondition(AlbumServer.webInvitation(from: handoff.url!) == nil)
        precondition(server.invitationCode(URL(string: "https://example.net:8443/trips/invite/" + id)!) == id)
        precondition(AlbumScanTarget(code) == .service(scanned))
        precondition(AlbumScanTarget(setup.url!) == .service(URL(string: api)!))
        precondition(AlbumScanTarget(invite) == .invitation(invite, api: nil))
        precondition(AlbumScanTarget.inferredAPI(for: invite)?.absoluteString == "https://nas.example.net:8443/friend-albums")
        let prefixed = URL(string: "https://nas.example.net/team/a/" + id)!
        precondition(AlbumScanTarget.inferredAPI(for: prefixed)?.path == "/team/friend-albums")
        let custom = server.invitations.appendingPathComponent(id)
        precondition(AlbumScanTarget(AlbumScanTarget.invitationQR(custom, server: server)) == .invitation(custom, api: server.api))
        let ordinary = AlbumServer.hosted.invitations.appendingPathComponent(id)
        precondition(AlbumScanTarget.invitationQR(ordinary, server: .hosted) == ordinary)
        precondition(AlbumScanTarget(ordinary) == .invitation(ordinary, api: nil))
        precondition(AlbumScanTarget(AlbumServer.hosted.api.appendingPathComponent("connect")) == .service(AlbumServer.hosted.api))
        precondition(server.matchesInvitation(custom, apiHint: server.api))
        precondition(!server.matchesInvitation(custom, apiHint: scanned.appendingPathComponent("other")))
        let nas = AlbumServer(name: "NAS", api: URL(string: api)!, transfers: server.transfers,
                              invitations: URL(string: "https://nas.example.net/team/a")!,
                              storage: "NAS")
        let nasInvite = nas.invitations.appendingPathComponent(id)
        let hintedNAS = AlbumScanTarget.invitationQR(nasInvite, server: nas)
        precondition(AlbumScanTarget(hintedNAS) == .invitation(nasInvite, api: nas.api))
        precondition(!server.matchesInvitation(nasInvite))
        precondition(!nas.matchesInvitation(ordinary))
        for invalid in ["https://www.icloud.com/share/" + id, "https://icloud.com.cn/share/" + id,
                        "friendalbum://join?url=https://www.icloud.com/share/" + id,
                        "https://example.net/not-a-code", "http://example.net/a/" + id,
                        "https://name@example.net/a/" + id, "https://example.net/a/" + id + "?token=1"] {
            precondition(AlbumScanTarget(URL(string: invalid)!) == nil)
        }
        for wrong in ["https://example.net/trips/invite/", "https://example.net:8443/a/",
                      "https://elsewhere.example.net:8443/trips/invite/"] {
            precondition(server.invitationCode(URL(string: wrong + id)!) == nil)
        }
        for invalid in ["http://example.net", "https://name:password@example.net", "https://example.net/app?key=1"] {
            precondition((try? AlbumServer.baseURL(invalid)) == nil)
        }
        do {
            _ = try await AlbumServer.discover("https://example.net/incompatible", session: session)
            preconditionFailure("Unsupported protocol accepted")
        } catch AlbumServer.Problem.incompatible {}
        print("Verified v1 discovery, instance identity scope, invitation routing, member-scoped official capability without credential forwarding and incompatible server handling.")
    }
}
