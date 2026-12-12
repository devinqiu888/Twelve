import CloudKit
import Combine
import Foundation
import Security

@MainActor
final class AlbumConnections: ObservableObject {
    @Published private(set) var saved: [AlbumServer]
    @Published private(set) var library: AlbumLibrary?
    @Published private(set) var passwordServer: AlbumServer?
    enum Setup: Equatable { case scan, link(URL), connect(URL) }
    @Published var setup: Setup?
    func beginSetup(_ request: Setup) {
        setup = request
        settingsPresented = true
    }

    private var pendingPair: AlbumInstancePair?
    private var pairAfterSettings: AlbumInstancePair?
    @Published var claimPrompt: AlbumInstancePair?

    func beginPair(_ pair: AlbumInstancePair) {
        pendingInvite = nil
        claimPrompt = nil
        pendingPair = pair
        beginSetup(.link(pair.server))
    }

    func settingsClosed() {
        if let url = inviteAfterSettings {
            inviteAfterSettings = nil
            if active?.invitationCode(url) != nil { openSelectedInvite(url) }
        }
        if let pair = pairAfterSettings {
            claimPrompt = pair
            pairAfterSettings = nil
        }
        if loginServer == nil && deviceGate == nil && passwordServer == nil && openingInvite == nil {
            pendingPair = nil
            clearPendingInvite()
        }
    }

    func rememberName(_ name: String, for server: AlbumServer) {
        guard let index = saved.firstIndex(where: { $0.id == server.id }), saved[index].name != name else { return }
        saved[index].name = name
        defaults.set(try? JSONEncoder().encode(saved), forKey: savedKey)
    }

    @Published var settingsPresented = false
    @Published var linkError: String?
    @Published private(set) var pendingInvite: URL?
    @Published private(set) var loginServer: AlbumServer?
    @Published private(set) var deviceGate: AlbumServer?
    private var openingInvite: URL?

    func requireDeviceCode(for id: String) {
        guard let active, active.id == id, active.authentication == nil, deviceGate == nil else { return }
        deviceGate = active
        if let openingInvite { pendingInvite = openingInvite }
        library?.leaveServer()
        library = nil
    }

    func exitDeviceGate() {
        deviceGate = nil
        openingInvite = nil
        clearPendingInvite()
        defaults.removeObject(forKey: activeKey)
    }

    static var supportsLegacyCloudKit: Bool { Bundle.main.object(forInfoDictionaryKey: "CKSharingSupported") as? Bool == true }

    private let defaults: UserDefaults
    private let savedKey = "album.servers.v1"
    private let activeKey = "album.active-server.v1"
    var active: AlbumServer? { library?.service.cloud.server }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.data(forKey: savedKey).flatMap { try? JSONDecoder().decode([AlbumServer].self, from: $0) } ?? []
        if let id = defaults.string(forKey: activeKey), let server = saved.first(where: { $0.id == id }) {
            select(server)
        } else if Self.hasOriginalInstallation() {
            select(.hosted)
        }
    }

    private static func hasOriginalInstallation() -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.example.partypic") + ".device",
                                    kSecAttrAccount as String: "installation"]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func select(_ server: AlbumServer) {
        deviceGate = nil
        let closingSettings = settingsPresented
        settingsPresented = false
        if server.connectionPassword == 1 && NASConnectionPass(server: server).token() == nil {
            passwordServer = server
            return
        }
        passwordServer = nil
        if let pair = pendingPair, pair.server != server.api { pendingPair = nil }
        if pendingPair != nil, server.authentication == nil {
            pendingPair = nil
            linkError = "此实例需要先启用账号认证，才能认领服务。"
        }
        if server.authentication != nil, AlbumAccountService(server: server).stored()?.current != true {
            loginServer = server
            return
        }
        loginServer = nil
        saved.removeAll { $0.id == server.id }
        saved.insert(server, at: 0)
        defaults.set(try? JSONEncoder().encode(saved), forKey: savedKey)
        defaults.set(server.id, forKey: activeKey)
        if active != server {
            library?.leaveServer()
            library = AlbumLibrary(server: server)
        }
        if let pair = pendingPair, pair.server == server.api {
            pendingPair = nil
            if closingSettings { pairAfterSettings = pair } else { claimPrompt = pair }
        }
        if let url = pendingInvite, server.invitationCode(url) != nil {
            pendingInvite = nil
            if closingSettings {
                inviteAfterSettings = url
            } else {
                openSelectedInvite(url)
            }
        }
    }

    private var inviteAfterSettings: URL?

    private func openSelectedInvite(_ url: URL) {
        openingInvite = url
        Task { [library] in
            await library?.open(url: url)
            if self.openingInvite == url, self.library === library { self.openingInvite = nil }
        }
    }

    func handleScan(_ url: URL) {
        switch AlbumScanTarget(url) {
        case .service(let api):
            clearPendingInvite()
            pendingPair = nil
            beginSetup(.connect(api))
        case .claim(let pair): beginPair(pair)
        case .invitation(let invite, let hint):
            pendingPair = nil
            open(invite, apiHint: hint)
        case nil: linkError = AlbumError.link.localizedDescription
        }
    }

    func open(_ url: URL, apiHint: URL? = nil) {
        let host = url.host?.lowercased() ?? ""
        if Self.supportsLegacyCloudKit, url.scheme == "https", host == "icloud.com" || host.hasSuffix(".icloud.com") {
            if library == nil { select(.hosted) }
            Task { [library] in await library?.open(url: url) }
        } else if let active, active.invitationCode(url) != nil {
            pendingInvite = url
            select(active)
        } else if let known = saved.first(where: { $0.invitationCode(url) != nil }) {
            pendingInvite = url
            select(known)
        } else if let invite = try? AlbumServer.baseURL(url.absoluteString),
                  UUID(uuidString: invite.lastPathComponent) != nil,
                  let api = AlbumServer.hosted.invitationCode(invite) != nil ? AlbumServer.hosted.api : (apiHint ?? AlbumScanTarget.inferredAPI(for: invite)) {
            pendingInvite = invite
            beginSetup(.connect(api))
        } else {
            linkError = AlbumError.link.localizedDescription
        }
    }

    func open(_ metadata: CKShare.Metadata) {
        guard Self.supportsLegacyCloudKit else { return }
        if library == nil { select(.hosted) }
        Task { [library] in await library?.open(metadata: metadata) }
    }

    func clearPendingInvite() { pendingInvite = nil }

    private var checkingHostedAccount = false
    func loginExpired(for id: String) {
        guard let active, active.id == id else { return }
        if active.authentication == nil, id == AlbumServer.hosted.id {
            guard !checkingHostedAccount else { return }
            checkingHostedAccount = true
            Task {
                defer { checkingHostedAccount = false }
                do {
                    let discovered = try await AlbumServer.discover(id)
                    guard self.active == active, discovered.authentication == .feedMeBro else { return }
                    self.library?.leaveServer()
                    self.library = nil
                    self.select(discovered)
                } catch { if self.active == active { self.linkError = error.localizedDescription } }
            }
            return
        }
        library?.leaveServer()
        library = nil
        loginServer = active
    }

    func cancelLogin() {
        loginServer = nil
        claimPrompt = nil
        pairAfterSettings = nil
        pendingPair = nil
        pendingInvite = nil
        if library == nil { defaults.removeObject(forKey: activeKey) }
    }

    func passwordExpired(for id: String) {
        guard var server = active, server.id == id else { return }
        server.connectionPassword = 1
        library?.leaveServer()
        library = nil
        loginServer = nil
        passwordServer = server
    }

    func cancelPassword() {
        passwordServer = nil
        cancelLogin()
    }

    func signOut() {
        guard let active, active.authentication != nil else { return }
        do { try AlbumAccountService(server: active).forget() }
        catch { linkError = error.localizedDescription; return }
        library?.leaveServer()
        library = nil
        defaults.removeObject(forKey: activeKey)
        loginServer = active
    }
}
