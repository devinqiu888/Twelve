import SwiftUI

struct AlbumAuthorityAction: Identifiable {
    enum Operation: String {
        case verify, delegate, undelegate, offer, accept
        var title: String {
            switch self {
            case .verify: L10n.text("验证管理员身份")
            case .delegate: L10n.text("设为协管员")
            case .undelegate: L10n.text("撤销协管员")
            case .offer: L10n.text("邀请接任所有者")
            case .accept: L10n.text("接受所有权移交")
            }
        }
    }
    let operation: Operation
    let memberID: String
    let name: String
    var id: String { operation.rawValue + ":" + memberID }
}

extension TwelveAPI {
    func authorize(_ action: AlbumAuthorityAction, album: Album.ID, code: String) async throws {
        let scope = [album.zone, action.operation.rawValue, action.memberID].joined(separator: ":")
        let proof = try await AlbumAccountService(server: server).adminProof(scope: scope, code: code)
        let body = try JSONEncoder().encode(["action": action.operation.rawValue, "id": action.memberID, "proof": proof])
        _ = try await call(Empty.self, album.zone + "/authority", method: "POST", body: body)
    }
}

struct AlbumAuthorityView: View {
    let album: Album
    let api: TwelveAPI
    let action: AlbumAuthorityAction
    var presentedAsSheet = false
    let completed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        AlbumForm {
            Section {
                LabeledContent(L10n.text("相册"), value: album.title)
                if !action.name.isEmpty { LabeledContent(L10n.text("成员"), value: action.name) }
                LabeledContent(L10n.text("认证服务"), value: api.server.authenticationBaseURL?.host() ?? "")
            }
            Section {
                SecureField(L10n.text("粘贴账号登录码"), text: $code).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(action.operation.title) { Task { await submit() } }.albumGlassButton()
                    .disabled(!AlbumAccountService(server: api.server).accepts(code: code))
            } footer: { Text(AlbumAccountService.loginCodeHelp) }
            if busy { ProgressView() }
        }
        .disabled(busy).interactiveDismissDisabled(busy)
        .navigationBarBackButtonHidden(busy && !presentedAsSheet)

        .albumPageBackground()
        .albumMessageAlert($message, title: L10n.text("管理员操作"))
        .navigationTitle(action.operation.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if presentedAsSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("取消")) { dismiss() }.disabled(busy)
                }
            }
        }
    }
    private func submit() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.authorize(action, album: album.id, code: code.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
            completed()
        } catch { message = albumErrorMessage(error) }
    }
}
