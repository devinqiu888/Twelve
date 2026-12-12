import SwiftUI

extension Notification.Name {
    static let deviceAdmissionRequired = Notification.Name("Twelve.deviceAdmissionRequired")
}

enum ShortDeviceAdmissionCode {
    private static let alphabet = Set("23456789ABCDEFGHJKMNPQRSTUVWXYZ".utf8)
    private static let whitespace = CharacterSet(charactersIn: " \t\r\n\u{0B}\u{0C}")

    static func normalize(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: whitespace)
        return String(decoding: trimmed.utf8.map { (97...122).contains($0) ? $0 - 32 : $0 }, as: UTF8.self)
    }

    static func accepts(_ input: String) -> Bool { input.utf8.allSatisfy(alphabet.contains) }

    static func complete(_ input: String) -> Bool { input.utf8.count == 5 && accepts(input) }
}

private enum OfficialDeviceAdmissionUnavailable: LocalizedError {
    case unavailable

    var errorDescription: String? { L10n.text("官方服务暂未开放五位邀请码准入，请稍后重试。") }
}

extension TwelveAPI {
    func admitShortDevice(code rawCode: String) async throws -> AlbumServer {
        let code = ShortDeviceAdmissionCode.normalize(rawCode)
        guard ShortDeviceAdmissionCode.complete(code) else { throw URLError(.badURL) }
        return try await verifyOfficialDevice(code: code)
    }

    @discardableResult
    func verifyOfficialDevice(code: String? = nil) async throws -> AlbumServer {
        guard server.isHosted else { throw OfficialDeviceAdmissionUnavailable.unavailable }
        let credential = try await AlbumDeviceIdentity.shared.credential(for: server.identityScope)
        let current = try await AlbumServer.discover(server.id, officialCredential: credential)
        guard current.supportsShortDeviceAdmission else { throw OfficialDeviceAdmissionUnavailable.unavailable }
        try await OfficialAppAttest.shared.verifyDevice(credential: credential, code: code)
        return current
    }

    func replaceRevokedOfficialDeviceKey() async throws {
        guard server.isHosted else { throw OfficialDeviceAdmissionUnavailable.unavailable }
        let credential = try await AlbumDeviceIdentity.shared.credential(for: server.identityScope)
        let current = try await AlbumServer.discover(server.id, officialCredential: credential)
        guard current.supportsShortDeviceAdmission else { throw OfficialDeviceAdmissionUnavailable.unavailable }
        try await OfficialAppAttest.shared.replaceRevokedKey(credential: credential)
        try await OfficialAppAttest.shared.verifyDevice(credential: credential)
    }

    func admitDevice(code: String) async throws {
        guard !server.isHosted else { throw OfficialDeviceAdmissionUnavailable.unavailable }
        struct Admission: Decodable { let admitted: Bool }
        let result = try await call(Admission.self, "admission", method: "POST",
                                    body: JSONEncoder().encode(["code": code]))
        guard result.admitted else { throw URLError(.badServerResponse) }
    }
}

struct DeviceAdmissionView: View {
    let server: AlbumServer
    @ObservedObject var connections: AlbumConnections
    @State private var code = ""
    @State private var busy = false
    @State private var confirmingReplacement = false
    @State private var registered = false
    @State private var admissionRequired = false
    @State private var needsKeyRecovery = false
    @State private var message: String?
    private var legacyCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var canSubmit: Bool {
        if server.isHosted { return admissionRequired && ShortDeviceAdmissionCode.complete(code) }
        return legacyCode.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil
    }

    var body: some View {
        NavigationStack {
            Group {
                if server.isHosted {
                    officialEntry
                } else {
                    AlbumForm {
                        SampleAlbumButton()
                        Section {
                            LabeledContent(L10n.text("相册服务"), value: server.api.host() ?? server.name)
                            SecureField(L10n.text("设备准入码"), text: $code)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .disabled(busy)
                            Button(L10n.text("申请加入"), action: redeem).disabled(!canSubmit || busy)
                        } footer: {
                            Text(L10n.text("向服务管理员索取设备准入码。提交后，服务会验证这台设备的加入资格。"))
                        }
                    }
                }
            }
            .task(id: server.id) {
                if server.isHosted { await checkExistingSeat() }
            }
            .albumPageBackground()
            .navigationTitle(server.isHosted ? L10n.text("官方邀请码") : L10n.text("申请加入自建服务"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("返回")) { connections.exitDeviceGate() }.disabled(busy)
                }
                if server.isHosted {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if admissionRequired && (!registered || needsKeyRecovery) {
                            Menu {
                                if !registered && !needsKeyRecovery {
                                    Button(L10n.text("注册这台设备")) { register() }
                                }
                                if needsKeyRecovery {
                                    Button(L10n.text("恢复设备验证密钥")) { confirmingReplacement = true }
                                }
                            } label: {
                                Label(L10n.text("设备选项"), systemImage: "ellipsis")
                            }
                            .disabled(busy)
                        }
                        Button(L10n.text("加入"), action: redeem)
                            .disabled(!canSubmit || busy)
                            .accessibilityIdentifier("official.join")
                    }
                }
            }
            .alert(L10n.text("更换设备验证密钥？"), isPresented: $confirmingReplacement) {
                Button(L10n.text("换钥并注册"), role: .destructive) { register(replacingRevokedKey: true) }
                Button(L10n.text("取消"), role: .cancel) {}
            } message: {
                Text(L10n.text("请在运维确认撤销旧密钥后继续。现有设备身份和待加入的相册会保留。"))
            }
            .albumMessageAlert($message)
        }
    }

    private var officialEntry: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 16) {
                    if admissionRequired {
                        InviteCodeField(label: L10n.text("官方邀请码"), code: $code, onSubmit: redeem,
                                        prepareInsertion: ShortDeviceAdmissionCode.normalize,
                                        accepts: ShortDeviceAdmissionCode.accepts)
                            .disabled(busy)
                        Text(L10n.text("输入签发方提供的五位邀请码"))
                            .font(.subheadline)
                            .foregroundStyle(AlbumPaper.muted)
                            .multilineTextAlignment(.center)
                    }
                    if busy { ProgressView(admissionRequired ? L10n.text("正在验证") : L10n.text("正在检查已有准入")) }
                    if !busy && !admissionRequired {
                        Button(L10n.text("重新检查已有准入")) { Task { await checkExistingSeat() } }
                    }
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func redeem() {
        guard canSubmit else { return }
        perform { api in
            let admittedServer: AlbumServer
            if server.isHosted {
                admittedServer = try await api.admitShortDevice(code: code)
            } else {
                try await api.admitDevice(code: legacyCode)
                admittedServer = server
            }
            if connections.deviceGate == server { connections.select(admittedServer) }
        }
    }

    private func register(replacingRevokedKey: Bool = false) {
        perform { api in
            if replacingRevokedKey { try await api.replaceRevokedOfficialDeviceKey() }
            else { try await api.verifyOfficialDevice() }
            registered = true
            needsKeyRecovery = false
            message = L10n.text("设备已注册，可以请签发方提供邀请码。")
        }
    }

    @MainActor
    private func checkExistingSeat() async {
        guard !busy, connections.deviceGate == server else { return }
        busy = true
        defer { busy = false }
        do {
            let discovered = try await AlbumServer.discover(server.id)
            guard discovered.authentication == nil else { throw OfficialDeviceAdmissionUnavailable.unavailable }
            do {
                _ = try await TwelveAPI(server: discovered).instance()
            } catch let error as AlbumHTTPError where error.status == 403 && error.code == "ADMISSION_REQUIRED" {
                guard discovered.supportsShortDeviceAdmission else { throw OfficialDeviceAdmissionUnavailable.unavailable }
                try Task.checkCancellation()
                admissionRequired = true
                return
            }
            try Task.checkCancellation()
            if connections.deviceGate == server { connections.select(discovered) }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    private func perform(_ operation: @escaping (TwelveAPI) async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await operation(TwelveAPI(server: server))
            } catch is CancellationError {
            } catch let problem as OfficialAppAttest.Problem where problem == .recovery || problem == .rejected || problem == .assertionUnconfirmed {
                needsKeyRecovery = true
                if let member = try? await AlbumDeviceIdentity.shared.identifier(for: server.identityScope) {
                    message = L10n.text("%1$@ 设备编号：%2$@", String(describing: problem.localizedDescription), String(describing: member.prefix(8)))
                } else {
                    message = problem.localizedDescription
                }
            } catch let error as AlbumHTTPError where server.isHosted && error.code == "ADMISSION_REQUIRED" {
                admissionRequired = true
                message = L10n.text("这台设备需要五位邀请码才能加入官方服务。")
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
