import SwiftUI

struct AlbumAuthorityAction: Identifiable {
    enum Operation: String {
        case verify, delegate, undelegate, offer, accept
        var title: String {
            switch self {
            case .verify: "验证管理员身份"
            case .delegate: "设为协管员"
            case .undelegate: "撤销协管员"
            case .offer: "邀请接任所有者"
            case .accept: "接受所有权移交"
            }
        }
    }
    let operation: Operation
    let memberID: String
    let name: String
    var id: String { operation.rawValue + ":" + memberID }
}

extension PartyPicAPI {
    func authorize(_ action: AlbumAuthorityAction, album: Album.ID, phone: String, code: String, federated: String? = nil) async throws {
        let scope = [album.zone, action.operation.rawValue, action.memberID].joined(separator: ":")
        let proof = try await AlbumAccountService(server: server).adminProof(scope: scope, phone: phone, code: code, federated: federated)
        let body = try JSONEncoder().encode(["action": action.operation.rawValue, "id": action.memberID, "proof": proof])
        _ = try await call(Empty.self, album.zone + "/authority", method: "POST", body: body)
    }
}

struct AlbumAuthorityView: View {
    let album: Album
    let api: PartyPicAPI
    let action: AlbumAuthorityAction
    let completed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var phone = "+86"
    @State private var code = ""
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("相册", value: album.title)
                    if !action.name.isEmpty { LabeledContent("成员", value: action.name) }
                    LabeledContent("认证服务", value: api.server.authenticationBaseURL?.host() ?? "")
                }
                Section("验证当前账号") {
                    if api.server.authentication == .feedMeBro {
                        OfficialSignInButtons(service: AlbumAccountService(server: api.server), busy: $busy) { login in
                            try await api.authorize(action, album: album.id, phone: "", code: "", federated: login)
                            dismiss()
                            completed()
                        } failed: { message = albumErrorMessage($0) }
                        TextField("手机号（含国家区号）", text: $phone).textContentType(.telephoneNumber).keyboardType(.phonePad)
                        Button("获取短信验证码") { Task { await submit(sendCode: true) } }
                            .disabled(!AlbumAccountService.validPhone(phone))
                        TextField("六位验证码", text: $code).textContentType(.oneTimeCode).keyboardType(.numberPad)
                    } else {
                        SecureField("个人登录码", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Button(action.operation.title) { Task { await submit(sendCode: false) } }.disabled(!AlbumAccountService(server: api.server).accepts(phone: phone, code: code))
                }
                if let message { Text(message) }
                if busy { ProgressView() }
            }
            .disabled(busy).interactiveDismissDisabled(busy)
            .navigationTitle(action.operation.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) } }
        }
    }
    private func submit(sendCode: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if sendCode {
                try await AlbumAccountService(server: api.server).sendCode(phone: phone)
                message = "验证码已发送"
            } else {
                try await api.authorize(action, album: album.id, phone: phone, code: code.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
                completed()
            }
        } catch { message = albumErrorMessage(error) }
    }
}
