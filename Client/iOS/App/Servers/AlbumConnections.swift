import Combine
import Foundation
import Security

@MainActor
final class AlbumConnections: ObservableObject {
    @Published private(set) var saved: [AlbumServer]
    @Published private(set) var library: AlbumLibrary?
    @Published private(set) var passwordServer: AlbumServer?
    enum Setup: Equatable { case manual, link(URL) }
    @Published var setup: Setup?
    func beginSetup(_ request: Setup) {
        cancelDiscovery()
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
        if let scan = scanAfterSettings {
            scanAfterSettings = nil
            inviteAfterSettings = nil
            pairAfterSettings = nil
            handleScan(scan)
            return
        }
        if let url = inviteAfterSettings {
            inviteAfterSettings = nil
            if deviceGate?.matchesInvitation(url) == true {
                pendingInvite = url
            } else if active?.matchesInvitation(url) == true {
                openSelectedInvite(url)
            }
        }
        if let pair = pairAfterSettings {
            claimPrompt = pair
            pairAfterSettings = nil
        }
        if loginServer == nil && deviceGate == nil && passwordServer == nil && openingInvite == nil {
            pendingPair = nil
            retainOnlyOfficialInvite()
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
    @Published private var discovery: Task<Void, Never>?
    var isDiscovering: Bool { discovery != nil }
    private var scanAfterSettings: URL?

    func requireDeviceCode(for id: String) {
        guard let active, active.id == id, active.authentication == nil, deviceGate == nil else { return }
        deviceGate = active
        if let openingInvite { pendingInvite = openingInvite }
        library?.leaveServer()
        library = nil
    }

    func beginOfficialAdmission() {
        cancelDiscovery()
        deviceGate = .hosted
        settingsPresented = false
    }

    func exitDeviceGate() {
        deviceGate = nil
        if library == nil {
            openingInvite = nil
            retainOnlyOfficialInvite()
            defaults.removeObject(forKey: activeKey)
            defaults.set(true, forKey: choseAnotherServiceKey)
        }
    }

    private let defaults: UserDefaults
    private let savedKey = "album.servers.v1"
    private let activeKey = "album.active-server.v1"
    private let choseAnotherServiceKey = "album.chose-another-service.v1"
    var active: AlbumServer? { library?.service.cloud.server }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.data(forKey: savedKey).flatMap { try? JSONDecoder().decode([AlbumServer].self, from: $0) } ?? []
        saved = saved.map(\.withoutDeviceAdmissionPolicy)
        if let id = defaults.string(forKey: activeKey), let server = saved.first(where: { $0.id == id }) {
            select(server)
        } else if !defaults.bool(forKey: choseAnotherServiceKey), Self.hasOriginalInstallation() {
            select(.hosted)
        }
    }

    private static func hasOriginalInstallation() -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.example.twelve") + ".device",
                                    kSecAttrAccount as String: "installation"]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func select(_ discovered: AlbumServer) {
        var server = discovered.withoutDeviceAdmissionPolicy
        if server.isHosted {
            server.authentication = nil
            server.authenticationBaseURL = nil
            server.connectionPassword = nil
        } else if server.authentication == .feedMeBro {
            linkError = AlbumServer.Problem.incompatible.localizedDescription
            return
        }
        cancelDiscovery()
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
            linkError = L10n.text("此实例需要先启用账号认证，才能认领服务。")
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
            openingInvite = nil
            library?.leaveServer()
            library = AlbumLibrary(server: server)
        }
        if let pair = pendingPair, pair.server == server.api {
            pendingPair = nil
            if closingSettings { pairAfterSettings = pair } else { claimPrompt = pair }
        }
        if let url = pendingInvite, server.matchesInvitation(url) {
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
        guard openingInvite != url else { return }
        openingInvite = url
        Task { [library] in
            await library?.open(url: url)
            if self.openingInvite == url, self.library === library { self.openingInvite = nil }
        }
    }

    func handleScan(_ url: URL) {
        if settingsPresented {
            scanAfterSettings = url
            settingsPresented = false
            return
        }
        switch AlbumScanTarget(url) {
        case .service(let api):
            clearPendingInvite()
            pendingPair = nil
            if api == AlbumServer.hosted.api { beginOfficialAdmission() }
            else { discoverDestination(api, invitation: nil) }
        case .claim(let pair): beginPair(pair)
        case .invitation(let invite, let hint):
            pendingPair = nil
            open(invite, apiHint: hint)
        case nil: linkError = AlbumError.link.localizedDescription
        }
    }

    func open(_ url: URL, apiHint: URL? = nil) {
        cancelDiscovery()
        let official = AlbumServer.hosted.invitationCode(url) != nil
        if let apiHint, official && apiHint != AlbumServer.hosted.api {
            linkError = AlbumServer.Problem.invitation.localizedDescription
            return
        }
        if deviceGate?.matchesInvitation(url, apiHint: apiHint) == true {
            pendingInvite = url
        } else if official {
            guard openingInvite != url else { return }
            pendingInvite = url
            if active?.isHosted != true && !saved.contains(where: \.isHosted) {
                beginOfficialAdmission()
            } else {
                discoverDestination(AlbumServer.hosted.api, invitation: url)
            }
        } else if let active, active.matchesInvitation(url, apiHint: apiHint) {
            pendingInvite = url
            select(active)
        } else if let known = saved.first(where: { $0.matchesInvitation(url, apiHint: apiHint) }) {
            pendingInvite = url
            select(known)
        } else if let invite = try? AlbumServer.baseURL(url.absoluteString),
                  UUID(uuidString: invite.lastPathComponent) != nil,
                  let api = apiHint ?? AlbumScanTarget.inferredAPI(for: invite) {
            pendingInvite = nil
            discoverDestination(api, invitation: invite)
        } else {
            linkError = AlbumError.link.localizedDescription
        }
    }

    private func discoverDestination(_ api: URL, invitation: URL?) {
        cancelDiscovery()
        discovery = Task {
            defer { if !Task.isCancelled { discovery = nil } }
            do {
                try Task.checkCancellation()
                let server: AlbumServer
                do {
                    server = try await AlbumServer.discover(api.absoluteString)
                } catch {
                    guard api == AlbumServer.hosted.api, let cached = saved.first(where: \.isHosted) else { throw error }
                    server = cached
                }
                try Task.checkCancellation()
                if let invitation, !server.matchesInvitation(invitation) {
                    throw AlbumServer.Problem.invitation
                }
                pendingInvite = invitation
                select(server)
            } catch {
                if !Task.isCancelled { linkError = error.localizedDescription }
            }
        }
    }

    private func cancelDiscovery() {
        discovery?.cancel()
        discovery = nil
    }

    private func retainOnlyOfficialInvite() {
        if let url = pendingInvite, AlbumServer.hosted.invitationCode(url) == nil { clearPendingInvite() }
    }

    func clearPendingInvite() {
        cancelDiscovery()
        pendingInvite = nil
    }

    func loginExpired(for id: String) {
        guard let active, active.id == id else { return }
        if active.isHosted { requireDeviceCode(for: id); return }
        guard active.authentication == .personal else { return }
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
