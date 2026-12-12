import SwiftUI

struct NASPasswordView: View {
    let server: AlbumServer
    @ObservedObject var connections: AlbumConnections
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("目标服务", value: server.api.host() ?? server.name)
                    SecureField("服务连接密码", text: $password)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if let error { Text(error).foregroundStyle(.red) }
                    Button(busy ? "正在验证…" : "验证并连接") {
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
                    Text("密码由这台私人 NAS 的部署者提供，与账号密码不同。连接后仍需取得相册邀请或成员权限。")
                }
            }
            .navigationTitle("连接私人服务")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { connections.cancelPassword() } } }
        }
    }
}
