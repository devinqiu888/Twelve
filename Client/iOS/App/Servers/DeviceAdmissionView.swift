import SwiftUI

extension Notification.Name {
    static let deviceAdmissionRequired = Notification.Name("PartyPic.deviceAdmissionRequired")
}

extension PartyPicAPI {
    func admitDevice(code: String) async throws {
        struct Admission: Decodable { let admitted: Bool }
        let result = try await call(Admission.self, "admission", method: "POST",
                                    body: JSONEncoder().encode(["code": code]))
        guard result.admitted else { throw URLError(.badServerResponse) }
    }
}

struct DeviceAdmissionView: View {
    let server: AlbumServer
    @ObservedObject var connections: AlbumConnections
    @State private var input = ""
    @State private var busy = false
    @State private var message: String?
    private var code: String { input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    var body: some View {
        NavigationStack {
            Form {
                SampleAlbumButton()
                Section {
                    LabeledContent("相册服务", value: server.isHosted ? "PartyPic 官方服务" : (server.api.host() ?? server.name))
                    SecureField(server.isHosted ? "官方设备邀请码" : "设备准入码", text: $input)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("允许这台设备加入") {
                        busy = true
                        Task {
                            defer { busy = false }
                            do {
                                try await PartyPicAPI(server: server).admitDevice(code: code)
                                if connections.deviceGate == server { connections.select(server) }
                            } catch { message = error.localizedDescription }
                        }
                    }.disabled(busy || code.range(of: "^[a-f0-9]{32}$", options: .regularExpression) == nil)
                } footer: { Text("此实例最多接纳 50 台设备，无需注册账号。准入码由部署者发放，不是相册分享链接。") }
                if let message { Text(message) }
                Button("选择其他服务") { connections.exitDeviceGate() }.disabled(busy)
            }.navigationTitle("加入这台设备")
        }
    }
}
