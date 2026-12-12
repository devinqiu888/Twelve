import SwiftUI

struct NASPasswordView: View {
    let server: AlbumServer
    @ObservedObject var connections: AlbumConnections
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            AlbumForm {
                Section {
                    LabeledContent(L10n.text("目标服务"), value: server.api.host() ?? server.name)
                    SecureField(L10n.text("连接密码或邀请码"), text: $password)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(busy ? L10n.text("正在验证…") : L10n.text("验证并连接")) {
                        busy = true
                        error = nil
                        Task {
                            defer { busy = false }
                            do {
                                try await NASConnectionPass(server: server).connect(password)
                                password = ""
                                if connections.passwordServer?.id == server.id { connections.select(server) }
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(busy || password.isEmpty)
                } footer: {
                    Text(L10n.text("请输入站长提供的服务连接密码或五位邀请码。连接后仍需取得相册邀请或成员权限。"))
                }
            }
            .albumPageBackground()
            .albumMessageAlert($error, title: L10n.text("无法连接服务"))
            .navigationTitle(L10n.text("连接自建服务"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("取消")) { connections.cancelPassword() } } }
        }
    }
}
