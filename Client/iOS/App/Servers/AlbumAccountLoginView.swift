import SwiftUI

struct AlbumAccountLoginView: View {
    let server: AlbumServer
    @ObservedObject var connections: AlbumConnections
    @State private var code = ""
    @State private var message: String?
    @State private var busy = false
    @State private var operation: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            AlbumForm {
                SampleAlbumButton()
                Section(L10n.text("相册服务")) {
                    LabeledContent(L10n.text("相册服务"), value: server.api.host() ?? server.name)
                    LabeledContent(L10n.text("认证服务"), value: server.authenticationBaseURL?.host() ?? "")
                }
                Section {
                    SecureField(L10n.text("粘贴账号登录码"), text: $code)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(L10n.text("登录并连接服务")) { perform() }
                        .disabled(busy || !AlbumAccountService(server: server).accepts(code: code))
                } header: {
                    Text(L10n.text("登录自建服务账号"))
                } footer: {
                    Text(AlbumAccountService.loginCodeHelp)
                }
                if busy { ProgressView() }
            }
            .albumPageBackground()
            .albumMessageAlert($message, title: L10n.text("登录相册"))
            .navigationTitle(L10n.text("登录相册")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("取消")) { operation?.cancel(); connections.cancelLogin() }
                }
            }
        }
        .onDisappear { operation?.cancel() }
    }

    private func perform() {
        guard !busy else { return }
        busy = true
        message = nil
        let service = AlbumAccountService(server: server)
        operation = Task {
            defer { busy = false }
            do {
                let grant = try await service.signIn(code: code.trimmingCharacters(in: .whitespacesAndNewlines))
                try Task.checkCancellation()
                try service.save(grant)
                connections.select(server)
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

}
