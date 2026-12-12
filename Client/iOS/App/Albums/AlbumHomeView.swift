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
    @State private var scanning = false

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
                    if !library.albums.isEmpty {
                        Text(L10n.text("共 %1$@ 本相册", String(describing: library.albums.count))).font(.subheadline).foregroundStyle(AlbumPaper.muted)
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
                            Label(L10n.text("未能读取相册"), systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                        } description: {
                            Text(failure)
                        } actions: {
                            Button(L10n.text("重新读取")) { Task { await library.refresh() } }
                                .disabled(library.loading)
                        }
                    } else if !library.hasLoadedList || library.loading {
                        ProgressView(L10n.text("正在读取相册")).frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        VStack(spacing: 14) {
                            AlbumPrints()
                            Text(L10n.text("这里会收藏你的相册")).font(.title3.bold())
                            Text(L10n.text("新建第一本，或加入好友分享的相册。")).font(.subheadline).foregroundStyle(AlbumPaper.muted)
                            if instance?.canCreate != false { Button(L10n.text("新建相册")) { presentCreate() }
                                .buttonStyle(.borderedProminent).foregroundStyle(AlbumPaper.onAccent).controlSize(.large) }
                            Button(L10n.text("通过链接加入")) { presentJoin() }.frame(minHeight: 44)
                        }
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 28)
                .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
            }
            .albumPageBackground()
            .disabled(submitting)
            .overlay { if submitting { ProgressView().padding().background(AlbumPaper.panel, in: Capsule()) } }
            .navigationTitle(L10n.text("我的相册"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { connections.settingsPresented = true } label: {
                        Text(serviceName).lineLimit(1).truncationMode(.tail)
                    }
                    .accessibilityLabel(L10n.text("服务设置，%1$@", serviceName))
                    .accessibilityIdentifier("service.settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if instance?.canCreate != false {
                            Button { presentCreate() } label: { Label(L10n.text("新建相册"), systemImage: "photo.badge.plus") }
                        }
                        Button { presentJoin() } label: { Label(L10n.text("通过链接加入"), systemImage: "link") }
                        Button { scanning = true } label: { Label(L10n.text("扫一扫"), systemImage: "qrcode.viewfinder") }
                    } label: { Label(L10n.text("添加相册"), systemImage: "plus") }
                }
            }
            .navigationDestination(for: Album.self) { album in
                AlbumView(album: album, library: library).id(album.id)
            }
            .refreshable { await library.refresh(); await refreshInstance() }
        }
        .tint(AlbumPaper.accent)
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
            NavigationStack { AlbumInstanceView(api: library.service.cloud, pair: connections.claimPrompt, presentedAsSheet: true, updated: updateInstance) }
        }
        .albumScanner(isPresented: $scanning, connections: connections)
        .onChange(of: phase) { _, new in
            if new == .active { Task { await refreshInstance() } }
        }
        .alert(L10n.text("拾贰"), isPresented: Binding(get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
            Button(L10n.text("好")) { library.message = nil }
        } message: { Text(library.message ?? "") }
        .background {
            if let invite = library.invitation { AlbumInvitationView(invitation: invite, library: library).id(invite.id) }
        }
        .sheet(item: $managing) { album in AlbumMembersView(album: album, library: library) }
        .alert(L10n.text("通过链接加入"), isPresented: $joining) {
            TextField(L10n.text("相册邀请链接"), text: $inviteLink)
                .keyboardType(.URL).textContentType(.URL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(L10n.text("取消"), role: .cancel) {}
            Button(L10n.text("继续")) {
                if let inviteURL { connections.open(inviteURL) }
            }
            .disabled(inviteURL == nil)
        } message: {
            Text(L10n.text("粘贴好友分享的 HTTPS 相册邀请链接。"))
        }
        .sheet(isPresented: $creating) {
            NavigationStack {
                AlbumForm {
                    Section(L10n.text("相册名称")) { TextField(L10n.text("例如：周末聚会"), text: $input) }
                    AlbumCreationSettingsFields(settings: $createSettings)
                    if library.service.cloud.server.isHosted {
                        Toggle(L10n.text("端到端加密"), isOn: $encrypted)
                        Text(encrypted
                            ? L10n.text("照片、视频和缩略图在上传前加密。开启后不能关闭，新设备需由相册所有者扫码授权。若所有持钥设备遗失，官方无法恢复照片。")
                            : L10n.text("关闭后，拥有官方存储读取权限的人可以查看上传的照片、视频和缩略图。"))
                            .font(.footnote).foregroundStyle(AlbumPaper.muted)
                    }
                }
                .albumPageBackground()
                .navigationTitle(L10n.text("新建相册")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(L10n.text("取消")) { creating = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.text("创建")) { createAlbum() }.disabled(trimmed.isEmpty)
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
            .accessibilityLabel(album.title + L10n.text("，") + (album.id.shared ? L10n.text("好友分享") : L10n.text("我拥有的")))
            let jobs = library.transfers(for: album.id)
            AlbumCardTransfers(uploads: jobs.uploads, saves: jobs.saves)
            if let count = album.pendingCount, count > 0 && album.canManageMembers {
                Button { managing = album } label: {
                    Label(L10n.text("%1$@ 条待审批", String(describing: count)), systemImage: "person.2").font(.subheadline)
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
        encrypted = library.service.cloud.server.isHosted
        creating = true
    }

    private func createAlbum() {
        let value = trimmed
        let settings = createSettings
        let encryptMedia = library.service.cloud.server.isHosted && encrypted
        creating = false
        submitting = true
        Task {
            defer { submitting = false }
            await library.open(create: value, settings: settings, encrypted: encryptMedia)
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
