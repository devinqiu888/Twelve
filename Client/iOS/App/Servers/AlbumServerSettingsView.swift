import SwiftUI

struct AlbumServerSettingsView: View {
    @ObservedObject var connections: AlbumConnections
    @Environment(\.dismiss) private var dismiss
    @State private var instance: AlbumInstance?
    @State private var scanning = false
    @State private var address = ""
    @State private var server: AlbumServer?
    @State private var error: String?
    @State private var checking = false
    @State private var probe: Task<Void, Never>?
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            AlbumForm {
                if let url = connections.pendingInvite {
                    Section(L10n.text("待加入的相册")) {
                        Label(AlbumServer.hosted.invitationCode(url) != nil ? L10n.text("拾贰 官方相册邀请") : (url.host ?? L10n.text("邀请链接")), systemImage: "link")
                        if let server, matchesInvitation(server) {
                            Button(L10n.text("切换到「") + server.name + L10n.text("」并打开邀请")) { connections.select(server) }.albumGlassButton()
                                .accessibilityIdentifier("service.invitation.continue")
                        } else if checking {
                            ProgressView(L10n.text("正在验证邀请来源"))
                        } else {
                            Text(L10n.text("请选择发出邀请的服务，或填写管理员提供的 API 地址。")).foregroundStyle(AlbumPaper.muted)
                        }
                    }
                }
                Section {
                    Button {
                        probe?.cancel()
                        checking = false
                        editing = false
                        scanning = true
                    } label: {
                        Label(L10n.text("扫一扫"), systemImage: "qrcode.viewfinder")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .albumGlassButton()
                    .accessibilityIdentifier("settings.scan")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                if let active = connections.active {
                    Section(L10n.text("当前服务")) {
                        if active.isHosted {
                            Text(active.connectionLabel)
                        } else {
                            DisclosureGroup(instance?.name ?? active.name) {
                                LabeledContent(L10n.text("存储位置"), value: active.storage)
                                endpoint(L10n.text("相册 API"), active.api)
                                endpoint(L10n.text("文件传输"), active.transfers)
                                endpoint(L10n.text("邀请链接"), active.invitations)
                            }
                            NavigationLink {
                                AlbumConnectionCodeView(server: active, name: instance?.name ?? active.name)
                            } label: {
                                Label(L10n.text("分享服务连接码"), systemImage: "qrcode")
                            }
                        }
                        if let instance, instance.isAdmin || instance.claimable, let api = connections.library?.service.cloud {
                            NavigationLink {
                                AlbumInstanceView(api: api, pair: nil) { value in
                                    self.instance = value
                                    connections.rememberName(value.name, for: api.server)
                                }
                            } label: {
                                Label(instance.isAdmin ? L10n.text("管理此服务") : L10n.text("认领此服务"), systemImage: "server.rack")
                            }
                        }
                        if active.authentication != nil {
                            Button(L10n.text("退出当前服务账号"), role: .destructive) {
                                connections.signOut()
                                dismiss()
                            }.albumGlassButton(tint: AlbumPaper.error)
                        }
                    }
                }
                let otherServers = connections.saved.filter {
                    $0.id != connections.active?.id || connections.pendingInvite != nil
                }
                if !otherServers.isEmpty {
                    Section(L10n.text("已连接的服务")) {
                        ForEach(otherServers) { instance in
                            Button { connections.select(instance) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(instance.name).foregroundStyle(AlbumPaper.ink)
                                        Text(instance.connectionLabel).font(.caption).foregroundStyle(AlbumPaper.muted)
                                    }
                                    Spacer()
                                    if instance.id == connections.active?.id {
                                        Image(systemName: "checkmark").accessibilityLabel(L10n.text("当前服务"))
                                    }
                                }.frame(minHeight: 44)
                            }.disabled(!matchesInvitation(instance))
                        }
                    }
                }
                Section {
                    TextField("https://albums.example.com", text: $address)
                        .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .textContentType(.URL).focused($editing).submitLabel(.go)
                        .accessibilityLabel(L10n.text("相册服务地址"))
                        .onSubmit { verify() }
                    Button { verify() } label: {
                        HStack {
                            if checking { ProgressView() }
                            Text(checking ? L10n.text("正在连接…") : L10n.text("连接服务"))
                        }
                    }.albumGlassButton().disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || checking)
                } header: { Text(L10n.text("手动连接服务")) } footer: {
                    Text(L10n.text("填写自建 Cloudflare 或 NAS 相册的 HTTPS 地址，包含完整的服务路径。"))
                }

                if server == nil, !connections.saved.contains(where: { $0.isHosted }),
                   connections.active != nil, matchesInvitation(.hosted) {
                    Button(L10n.text("加入 拾贰 官方服务")) {
                        connections.beginOfficialAdmission()
                    }.albumGlassButton()
                }
                if connections.active != nil {
                    Section { SampleAlbumButton() }
                }
                if let server {
                    Section(L10n.text("服务信息")) {
                        LabeledContent(L10n.text("名称"), value: server.name)
                        LabeledContent(L10n.text("存储位置"), value: server.storage)
                        if !server.isHosted {
                            endpoint(L10n.text("相册 API"), server.api)
                            endpoint(L10n.text("文件传输"), server.transfers)
                            endpoint(L10n.text("邀请链接"), server.invitations)
                        }
                        if connections.pendingInvite == nil {
                            Button(L10n.text("使用此服务")) { connections.select(server) }.albumGlassButton()
                        } else if !matchesInvitation(server) {
                            Text(L10n.text("此服务的邀请地址与待加入的链接不同。")).foregroundStyle(AlbumPaper.muted)
                        }
                    }
                }
            }

            .albumPageBackground()
            .albumMessageAlert($error, title: L10n.text("无法验证连接"))
            .navigationTitle(L10n.text("相册服务")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("关闭")) { dismiss() } } }
            .task(id: connections.active?.id) {
                instance = nil
                if let api = connections.library?.service.cloud {
                    let value = try? await api.instance()
                    if !Task.isCancelled { instance = value }
                }
            }
            .onAppear {
                if connections.setup == nil, address.isEmpty, let url = connections.pendingInvite,
                   AlbumServer.hosted.invitationCode(url) == nil,
                   url.deletingLastPathComponent().lastPathComponent == "a",
                   var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                    parts.path = ""
                    address = parts.url?.absoluteString ?? ""
                }
            }
            .onChange(of: address) { _, _ in
                probe?.cancel()
                server = nil
                error = nil
                checking = false
            }
            .task(id: connections.setup) {
                guard let request = connections.setup else { return }
                connections.setup = nil
                switch request {
                case .manual: editing = true
                case .link(let url):
                    scanning = false
                    verify(url.absoluteString, selectAfterDiscovery: connections.active == nil || connections.active?.api == url)
                }
            }
            .albumScanner(isPresented: $scanning, connections: connections)
            .onDisappear { probe?.cancel() }
        }
    }

    private func endpoint(_ label: String, _ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(AlbumPaper.muted)
            Text(url.absoluteString).font(.callout).textSelection(.enabled)
        }
    }

    private func matchesInvitation(_ server: AlbumServer) -> Bool {
        guard let url = connections.pendingInvite else { return true }
        return server.matchesInvitation(url)
    }

    private func verify() {
        guard !checking, !address.isEmpty else { return }
        let entry = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = URL(string: entry), let pair = AlbumInstancePair(link) {
            connections.beginPair(pair)
            return
        }
        let api = URL(string: entry).flatMap(AlbumServer.setupAddress(from:))
        verify(api?.absoluteString ?? entry, selectAfterDiscovery: true)
    }

    private func verify(_ input: String, selectAfterDiscovery: Bool) {
        probe?.cancel()
        editing = false
        server = nil
        error = nil
        checking = true
        probe = Task {
            defer { if !Task.isCancelled { checking = false } }
            do {
                let result = try await AlbumServer.discover(input)
                try Task.checkCancellation()
                if selectAfterDiscovery {
                    guard matchesInvitation(result) else { throw AlbumServer.Problem.invitation }
                    if result.isHosted { connections.beginOfficialAdmission() }
                    else { connections.select(result) }
                } else {
                    server = result
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
