import SwiftUI

struct AlbumHomeView: View {
    @ObservedObject var library: AlbumLibrary
    @ObservedObject var connections: AlbumConnections
    @EnvironmentObject private var lifecycle: AlbumSceneLifecycle
    private var phase: ScenePhase { lifecycle.phase }
    @State private var creating = false
    @State private var joining = false
    private static let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 14, alignment: .topLeading), count: 2)
    @State private var createSettings = AlbumCreationSettings()
    @State private var encrypted = false
    @State private var managing: Album?
    @State private var input = ""
    @State private var inviteLink = ""
    @State private var submitting = false
    @State private var instance: AlbumInstance?
    @State private var managePresented = false
    @State private var sharePresented = false
    @State private var scanning = false
    @State private var samplePresented = false
    @State private var scanned: URL?

    private var serviceName: String { instance?.name ?? library.service.cloud.server.name }
    private func updateInstance(_ value: AlbumInstance) {
        instance = value
        connections.rememberName(value.name, for: library.service.cloud.server)
    }
    private func refreshInstance() async {
        if let value = try? await library.service.cloud.instance(), !Task.isCancelled { updateInstance(value) }
    }

    var body: some View {
        NavigationStack(path: $library.path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("我的相册").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                        if !library.albums.isEmpty {
                            Text("共 \(library.albums.count) 本相册").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(library.applications) { application in
                        LabeledContent(application.title, value: application.status.title)
                            .font(.subheadline)
                    }
                    if !library.albums.isEmpty {
                        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 22) {
                            ForEach(library.albums) { album in
                                albumLink(album)
                            }
                        }
                    } else if let failure = library.listError {
                        ContentUnavailableView {
                            Label("未能读取相册", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                        } description: {
                            Text(failure)
                        } actions: {
                            Button("重新读取") { Task { await library.refresh() } }
                                .disabled(library.loading)
                        }
                    } else if !library.hasLoadedList || library.loading {
                        ProgressView("正在读取相册").frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        VStack(spacing: 14) {
                            AlbumPrints()
                            Text("这里会收藏你的相册").font(.title3.bold())
                            Text("新建第一本，或加入好友分享的相册。").font(.subheadline).foregroundStyle(.secondary)
                            if instance?.canCreate != false { Button("新建相册") { presentCreate() }
                                .buttonStyle(.borderedProminent).controlSize(.large) }
                            Button("通过链接加入") { presentJoin() }.frame(minHeight: 44)
                        }
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 28)
                .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
            }
            .background(AlbumPaper.background)
            .disabled(submitting)
            .overlay { if submitting { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
            .navigationTitle("我的相册").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("体验示例相册 · Explore Sample Album") { samplePresented = true }
                        Button { connections.settingsPresented = true } label: {
                            Label("切换相册服务", systemImage: "server.rack")
                        }
                        if instance?.isAdmin == true || instance?.claimable == true {
                            Button { managePresented = true } label: { Label(instance?.isAdmin == true ? "管理此服务" : "认领此服务", systemImage: "gearshape") }
                        }
                        if !library.service.cloud.server.isHosted {
                            Button { sharePresented = true } label: { Label("分享服务连接码", systemImage: "qrcode") }
                        }
                        if library.service.cloud.server.authentication != nil {
                            Button("退出当前服务账号") { connections.signOut() }
                        }
                    } label: { Text(serviceName).lineLimit(1).truncationMode(.tail) }
                    .accessibilityLabel("相册设置，" + serviceName)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if instance?.canCreate != false {
                            Button { presentCreate() } label: { Label("新建相册", systemImage: "photo.badge.plus") }
                        }
                        Button { presentJoin() } label: { Label("通过链接加入", systemImage: "link") }
                        Button { scanning = true } label: { Label("扫码加入", systemImage: "qrcode.viewfinder") }
                    } label: { Label("添加相册", systemImage: "plus") }
                }
            }
            .navigationDestination(for: Album.self) { album in
                AlbumView(album: album, library: library).id(album.id)
            }
            .refreshable { await library.refresh(); await refreshInstance() }
        }
        .tint(AlbumPaper.accent)
        .fullScreenCover(isPresented: $samplePresented) { SampleAlbumView() }
        .task(id: phase) {
            guard phase == .active else { return }
            await library.listen()
        }
        .task(id: [phase == .active, library.liveConnected]) {
            guard phase == .active else { return }
            await AlbumForegroundSync.run(every: library.liveConnected ? .seconds(30) : .seconds(3)) { first in
                await library.refresh(quiet: !first)
            }
        }
        .task { await refreshInstance() }
        .onChange(of: connections.claimPrompt, initial: true) { _, pair in
            if pair?.server == library.service.cloud.server.api { managePresented = true }
        }
        .sheet(isPresented: $managePresented, onDismiss: { connections.claimPrompt = nil }) {
            AlbumInstanceView(api: library.service.cloud, pair: connections.claimPrompt, updated: updateInstance)
        }
        .sheet(isPresented: $scanning, onDismiss: {
            if let url = scanned { scanned = nil; connections.handleScan(url) }
        }) {
            AlbumConnectionScanner { url in scanned = url; scanning = false }
        }
        .sheet(isPresented: $sharePresented) {
            NavigationStack {
                AlbumConnectionCodeView(server: library.service.cloud.server, name: serviceName)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { sharePresented = false } } }
            }
        }
        .onChange(of: phase) { _, new in
            if new == .active { Task { await refreshInstance() } }
        }
        .alert("PartyPic", isPresented: Binding(get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
            Button("好") { library.message = nil }
        } message: { Text(library.message ?? "") }
        .sheet(item: $library.invitation) { invite in
            AlbumInvitationView(invitation: invite, library: library)
        }
        .sheet(item: $managing) { album in AlbumMembersView(album: album, library: library) }
        .alert("通过链接加入", isPresented: $joining) {
            TextField("相册邀请链接", text: $inviteLink)
                .keyboardType(.URL).textContentType(.URL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("继续") {
                if let inviteURL { connections.open(inviteURL) }
            }
            .disabled(inviteURL == nil)
        } message: {
            Text("粘贴好友分享的 HTTPS 相册邀请链接。")
        }
        .sheet(isPresented: $creating) {
            NavigationStack {
                Form {
                    Section("相册名称") { TextField("例如：周末聚会", text: $input) }
                    AlbumCreationSettingsFields(settings: $createSettings)
                    if library.service.cloud.server.isHosted {
                        Toggle("端到端加密", isOn: $encrypted)
                        Text("开启后不能关闭。新设备需由相册所有者扫码授权；所有持钥设备遗失后，官方无法恢复照片。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("新建相册").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { creating = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("创建") { createAlbum() }.disabled(trimmed.isEmpty)
                    }
                }
            }
            .presentationDetents([.large])
        }
    }

    private func albumLink(_ album: Album) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            NavigationLink(value: album) {
                AlbumCoverView(album: album, library: library)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(album.title + "，" + (album.id.shared ? "好友分享" : "我拥有的"))
            let jobs = library.transfers(for: album.id)
            AlbumCardTransfers(uploads: jobs.uploads, saves: jobs.saves)
            if let count = album.pendingCount, count > 0 && album.canManageMembers {
                Button { managing = album } label: {
                    Label("\(count) 条待审批", systemImage: "person.2").font(.subheadline)
                }.frame(minHeight: 44)
            }
        }
    }

    private var trimmed: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var inviteURL: URL? {
        let value = inviteLink.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private func presentJoin() {
        inviteLink = ""
        joining = true
    }

    private func presentCreate() {
        input = ""
        createSettings = AlbumCreationSettings()
        encrypted = false
        creating = true
    }

    private func createAlbum() {
        let value = trimmed
        let settings = createSettings
        creating = false
        submitting = true
        Task {
            defer { submitting = false }
            await library.open(create: value, settings: settings, encrypted: encrypted)
        }
    }
}

private struct AlbumCardTransfers: View {
    @ObservedObject var uploads: AlbumUploads
    @ObservedObject var saves: AlbumBatchSave

    var body: some View {
        if uploads.running || saves.status != nil {
            AlbumTransferIndicators(uploads: uploads, state: saves.status, onAlbumCard: true)
        }
    }
}
