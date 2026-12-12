import SwiftUI

struct AlbumAccountLoginView: View {
    let server: AlbumServer
    @ObservedObject var connections: AlbumConnections
    @State private var phone = "+86"
    @State private var code = ""
    @State private var message: String?
    @State private var busy = false
    @State private var invite = ""
    @State private var pendingGrant: AlbumAccountService.Grant?
    @State private var operation: Task<Void, Never>?
    private var official: Bool { server.authentication == .feedMeBro }

    var body: some View {
        NavigationStack {
            Form {
                SampleAlbumButton()
                Section("相册服务") {
                    LabeledContent("相册服务", value: server.api.host() ?? server.name)
                    LabeledContent("认证服务", value: server.authenticationBaseURL?.host() ?? "")
                }
                Section {
                    if server.admission == "invite-50" {
                        TextField("公益准入码（已获准的账号可留空）", text: $invite)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    if let pendingGrant {
                        Button("验证准入码") {
                            busy = true
                            operation = Task {
                                defer { busy = false }
                                do { try await finish(pendingGrant) }
                                catch { if !Task.isCancelled { message = error.localizedDescription } }
                            }
                        }.disabled(busy)
                        Button("更换账号") { self.pendingGrant = nil; message = nil }.disabled(busy)
                    } else {
                    if official {
                        OfficialSignInButtons(service: AlbumAccountService(server: server), busy: $busy) { login in
                            try await finish(AlbumAccountService(server: server).exchange(login: login))
                        } failed: { message = $0.localizedDescription }
                        .disabled(busy)
                        TextField("手机号（含国家区号）", text: $phone)
                            .textContentType(.telephoneNumber).keyboardType(.phonePad)
                        Button("获取短信验证码") { perform(sendOnly: true) }
                            .disabled(!AlbumAccountService.validPhone(phone) || busy)
                        TextField("六位验证码", text: $code).textContentType(.oneTimeCode).keyboardType(.numberPad)
                    } else {
                        SecureField("管理员发给你的个人登录码", text: $code)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Button("登录并连接服务") { perform(sendOnly: false) }
                        .disabled(busy || !AlbumAccountService(server: server).accepts(phone: phone, code: code))
                    }
                } header: {
                    Text(official ? "使用 FeedMeBro 账号" : "使用自建账号")
                } footer: {
                    if let message { Text(message) }
                }
                if busy { ProgressView() }
            }
            .navigationTitle("登录相册").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { operation?.cancel(); connections.cancelLogin() }
                }
            }
        }
        .onDisappear { operation?.cancel() }
    }

    private func perform(sendOnly: Bool) {
        guard !busy else { return }
        busy = true
        message = nil
        let service = AlbumAccountService(server: server)
        operation = Task {
            defer { busy = false }
            do {
                if sendOnly {
                    try await service.sendCode(phone: phone)
                    try Task.checkCancellation()
                    message = "验证码已发送"
                } else {
                    let grant = try await service.signIn(phone: phone, code: code.trimmingCharacters(in: .whitespacesAndNewlines))
                    try Task.checkCancellation()
                    try await finish(grant)
                }
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private func finish(_ grant: AlbumAccountService.Grant) async throws {
        let service = AlbumAccountService(server: server)
        do { try await service.admit(grant, code: invite) }
        catch {
            try Task.checkCancellation()
            if grant.current { pendingGrant = grant }
            if (error as? AlbumHTTPError)?.status == 401 { pendingGrant = nil }
            throw error
        }
        try Task.checkCancellation()
        try service.save(grant)
        connections.select(server)
    }
}
