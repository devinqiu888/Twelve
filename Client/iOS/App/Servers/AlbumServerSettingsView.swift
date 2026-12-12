import SwiftUI

struct AlbumServerSettingsView: View {
    @ObservedObject var connections: AlbumConnections
    @Environment(\.dismiss) private var dismiss
    @State private var instance: AlbumInstance?
    @State private var managing = false
    @State private var scanning = false
    @State private var scanned: URL?
    @State private var address = ""
    @State private var server: AlbumServer?
    @State private var error: String?
    @State private var checking = false
    @State private var probe: Task<Void, Never>?
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                if let url = connections.pendingInvite {
                    Section("待加入的相册") {
                        Label(AlbumServer.hosted.invitationCode(url) != nil ? "PartyPic 官方相册邀请" : (url.host ?? "邀请链接"), systemImage: "link")
                        if let server, matchesInvitation(server) {
                            Button("切换到「" + server.name + "」并打开邀请") { connections.select(server) }
                                .accessibilityIdentifier("service.invitation.continue")
                        } else if checking {
                            ProgressView("正在验证邀请来源")
                        } else {
                            Text("请选择发出邀请的服务，或填写管理员提供的 API 地址。").foregroundStyle(.secondary)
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
                        Label("扫码连接", systemImage: "qrcode.viewfinder")
                    }
                }
                if let active = connections.active {
                    Section("当前服务") {
                        if let instance, instance.isAdmin || instance.claimable {
                            Button(instance.isAdmin ? "管理此服务" : "认领此服务") { managing = true }
                        }
                        if active.authentication != nil {
                            Button("退出当前服务账号", role: .destructive) {
                                connections.signOut()
                                dismiss()
                            }
                        }
                    }
                }
                if !connections.saved.isEmpty {
                    Section("已连接的服务") {
                        ForEach(connections.saved) { instance in
                            Button { connections.select(instance) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(instance.name).foregroundStyle(.primary)
                                        Text(instance.connectionLabel).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if instance.id == connections.active?.id {
                                        Image(systemName: "checkmark").accessibilityLabel("当前服务")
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
                        .accessibilityLabel("相册服务地址")
                        .onSubmit { verify() }
                    Button { verify() } label: {
                        HStack {
                            if checking { ProgressView() }
                            Text(checking ? "正在验证…" : "验证连接")
                        }
                    }.disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || checking)
                    if let error { Text(error).foregroundStyle(.red).accessibilityLabel("连接错误，" + error) }
                } header: { Text("连接自建服务") } footer: {
                    Text("填写自建相册或家庭 NAS 的 HTTPS 服务地址。如果管理员提供了完整路径，请一并填入。")
                }

                if server == nil, !connections.saved.contains(where: { $0.isHosted }),
                   connections.active != nil, matchesInvitation(.hosted) {
                    Button("加入 PartyPic 官方服务") {
                        verify(AlbumServer.hosted.api.absoluteString, selectAfterDiscovery: true)
                    }
                }
                if let server {
                    Section("服务信息") {
                        LabeledContent("名称", value: server.name)
                        LabeledContent("存储位置", value: server.storage)
                        if !server.isHosted {
                            endpoint("相册 API", server.api)
                            endpoint("文件传输", server.transfers)
                            endpoint("邀请链接", server.invitations)
                        }
                        if connections.pendingInvite == nil {
                            Button("使用此服务") { connections.select(server) }
                        } else if !matchesInvitation(server) {
                            Text("此服务的邀请地址与待加入的链接不同。").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("相册服务").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .task(id: connections.active?.id) {
                instance = nil
                if let api = connections.library?.service.cloud {
                    let value = try? await api.instance()
                    if !Task.isCancelled { instance = value }
                }
            }
            .sheet(isPresented: $managing) {
                if let api = connections.library?.service.cloud {
                    AlbumInstanceView(api: api, pair: nil) { value in
                        instance = value
                        connections.rememberName(value.name, for: api.server)
                    }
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
                case .scan: scanning = true
                case .connect(let url): verify(url.absoluteString, selectAfterDiscovery: true)
                case .link(let url):
                    scanned = nil
                    scanning = false
                    verify(url.absoluteString, selectAfterDiscovery: connections.active == nil || connections.active?.api == url)
                }
            }
            .sheet(isPresented: $scanning, onDismiss: {
                if let url = scanned {
                    scanned = nil
                    connections.handleScan(url)
                }
            }) {
                AlbumConnectionScanner { url in
                    scanned = url
                    scanning = false
                }
            }
            .onDisappear { probe?.cancel() }
        }
    }

    private func endpoint(_ label: String, _ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(url.absoluteString).font(.callout).textSelection(.enabled)
        }
    }

    private func matchesInvitation(_ server: AlbumServer) -> Bool {
        guard let url = connections.pendingInvite else { return true }
        return server.invitationCode(url) != nil
    }

    private func verify() {
        guard !checking, !address.isEmpty else { return }
        let entry = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = URL(string: entry), let pair = AlbumInstancePair(link) {
            connections.beginPair(pair)
            return
        }
        let api = URL(string: entry).flatMap(AlbumServer.setupAddress(from:))
        verify(api?.absoluteString ?? entry, selectAfterDiscovery: false)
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
                    connections.select(result)
                } else {
                    server = result
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
