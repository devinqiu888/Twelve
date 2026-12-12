import SwiftUI

struct AlbumMembersView: View {
    let album: Album
    @ObservedObject var library: AlbumLibrary
    var encryptionChanged: () -> Void = {}
    @State private var savingAlbumAction = false
    private var currentAlbum: Album { library.album(with: album.id) ?? album }
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lifecycle: AlbumSceneLifecycle
    private var phase: ScenePhase { lifecycle.phase }
    @State private var membership: AlbumMembership?
    @State private var secureAction: AlbumAuthorityAction?
    @State private var resetInvite = false
    @State private var feedback: String?
    @State private var remove: AlbumMembership.Person?
    @State private var busy = false
    @State private var readID = UUID()
    @State private var failure: String?
    @State private var confirmingAction: AlbumDestructiveAction?

    private var albumAction: AlbumDestructiveAction? {
        .forAlbum(library.album(with: album.id), capabilities: library.deletionCapabilities)
    }

    var body: some View {
        NavigationStack {
            confirmationDialogs
            .onChange(of: library.album(with: album.id)) { previous, current in
                if current == nil { dismiss() }
                if previous?.canManageMembers != current?.canManageMembers ||
                    previous?.id.shared != current?.id.shared {
                    readID = UUID()
                    membership = nil
                    busy = false
                    secureAction = nil
                    remove = nil
                    resetInvite = false
                    Task { await load() }
                }
            }
            .task(id: [phase == .active, library.liveConnected]) {
                guard phase == .active else { return }
                await AlbumForegroundSync.run(every: library.liveConnected ? .seconds(30) : .seconds(3)) { first in
                    await load(quiet: !first)
                }
            }
            .refreshable { await load() }
            .onChange(of: library.memberRevision) { _, _ in
                if library.memberChange == album.id.zone { Task { await load(quiet: true) } }
            }
            .confirmationDialog(L10n.text("从相册移除「") + (remove?.name ?? "") + L10n.text("」？"), isPresented: Binding(
                get: { remove != nil }, set: { if !$0 { remove = nil } }), presenting: remove) { person in
                Button(L10n.text("移除成员"), role: .destructive) { Task { await load(["action": "remove", "id": person.id]) } }
                Button(L10n.text("取消"), role: .cancel) {}
            }
        }
    }

    private var settingsPages: some View {
        settingsList

            .disabled(busy || savingAlbumAction)
            .albumPageBackground()
            .albumMessageAlert($feedback, title: L10n.text("相册设置"))
            .albumMessageAlert($failure, title: L10n.text("无法更新相册设置"))
            .navigationTitle(L10n.text("相册设置")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.text("完成")) { dismiss() } } }
            .sheet(item: $secureAction) { action in
                NavigationStack { authorityPage(action, presentedAsSheet: true) }
            }
    }

    private func authorityPage(_ action: AlbumAuthorityAction, presentedAsSheet: Bool = false) -> some View {
        AlbumAuthorityView(album: album, api: api, action: action, presentedAsSheet: presentedAsSheet) {
            feedback = action.operation == .verify ? L10n.text("管理员身份已验证") : L10n.text("管理员设置已更新")
            Task { await load(); await library.refresh() }
        }
    }

    private var confirmationDialogs: some View {
        settingsPages
            .alert(L10n.text("重置邀请链接？"), isPresented: $resetInvite) {
                Button(L10n.text("取消"), role: .cancel) {}
                Button(L10n.text("重置"), role: .destructive) {
                    Task {
                        do { _ = try await api.invite(album.id, reset: true); feedback = L10n.text("已生成新的邀请链接") }
                        catch { failure = albumErrorMessage(error) }
                    }
                }
            } message: { Text(L10n.text("之前分享的链接将失效，已加入的成员可以继续使用相册。")) }
            .alert(confirmingAction?.title ?? L10n.text("相册操作"), isPresented: Binding(
                get: { confirmingAction != nil }, set: { if !$0 { confirmingAction = nil } }
            ), presenting: confirmingAction) { action in
                Button(L10n.text("取消"), role: .cancel) {}
                Button(action.title, role: .destructive) {
                    guard !savingAlbumAction, albumAction == action else { return }
                    savingAlbumAction = true
                    Task {
                        defer { savingAlbumAction = false }
                        do { try await library.delete(action, album: album.id) }
                        catch { failure = albumErrorMessage(error) }
                    }
                }.disabled(savingAlbumAction || albumAction != action)
            } message: { action in Text(action.consequence(albumName: currentAlbum.title)) }
    }

    private var settingsList: some View {
        AlbumList {
            if api.server.isHosted {
                Section(L10n.text("安全")) {
                    NavigationLink {
                        AlbumEncryptionView(album: currentAlbum, api: api) {
                            encryptionChanged()
                            await library.refresh()
                        }
                    } label: {
                        LabeledContent {
                            Text(currentAlbum.keyID == nil ? L10n.text("未开启") : L10n.text("已开启"))
                        } label: { Label(L10n.text("端到端加密"), systemImage: "lock") }
                    }
                }
            }
            if currentAlbum.canManageMembers, let membership {
                let ownsAlbum = membership.isOwner ?? !album.id.shared
                Section(L10n.text("管理身份")) {
                    LabeledContent(L10n.text("我的角色"), value: ownsAlbum ? L10n.text("相册所有者") : L10n.text("协管员"))
                    LabeledContent(L10n.text("认证方式"), value: authenticationLabel)
                    if membership.isOwner == true && api.server.authentication != nil {
                        NavigationLink {
                            authorityPage(.init(operation: .verify, memberID: "0", name: ""))
                        } label: { Label(L10n.text("验证管理员身份"), systemImage: "person.badge.shield.checkmark") }
                    }
                    if ownsAlbum, let offeredTo = membership.offeredTo {
                        LabeledContent(L10n.text("等待接任"), value: offeredTo)
                        Button(L10n.text("撤回移交邀请")) { Task { await load(["action":"cancelOffer"]) } }.albumGlassButton()
                    }
                }
                if !membership.requests.isEmpty {
                    Section(L10n.text("待审批 · ") + String(membership.requests.count)) {
                        ForEach(membership.requests) { person in
                            approvalRow(person)
                        }
                    }
                }
                Section {
                    DisclosureGroup(L10n.text("已加入成员 · %1$@", String(describing: membership.members.count + 1))) {
                        LabeledContent(L10n.text("所有者"), value: ownsAlbum ? L10n.text("我") : L10n.text("相册所有者"))
                        ForEach(membership.members) { person in
                            memberRow(person, owner: ownsAlbum, roleSettings: membership.isOwner == true)
                        }
                    }
                } footer: {
                    if api.server.isHosted, api.server.authentication == nil {
                        Text(L10n.text("官方服务的每个共享相册最多可加入 50 台设备。"))
                    }
                }
                if membership.isOwner == true {
                    Section(L10n.text("资源限制")) {
                        NavigationLink { AlbumStorageView(album: album, api: api) } label: {
                            Label(L10n.text("空间与上传"), systemImage: "externaldrive")
                        }
                        NavigationLink { AlbumDownloadSettingsView(album: album, api: api) } label: {
                            Label(L10n.text("同时下载限制"), systemImage: "arrow.down.circle")
                        }
                    }
                }
                if ownsAlbum {
                    Section(L10n.text("加入方式")) {
                        Picker(L10n.text("持邀请链接的好友"), selection: Binding(get: { membership.mode }, set: { mode in
                            Task { await load(["action": "mode", "mode": mode.rawValue]) }
                        })) {
                            ForEach(AlbumJoinMode.allCases) { Text($0.title).tag($0) }
                        }
                        if membership.expires != nil {
                            Menu {
                                ForEach([1,7,30,0], id: \.self) { days in
                                    Button(days == 0 ? L10n.text("长期有效") : L10n.text("从现在起 %1$@ 天", String(describing: days))) {
                                        Task { await load(["action":"expiry","days":String(days)]) }
                                    }
                                }
                            } label: {
                                LabeledContent(L10n.text("邀请到期"), value: (membership.expires ?? 0) > 0
                                    ? Date(timeIntervalSince1970: (membership.expires ?? 0)/1000).formatted(date: .abbreviated, time: .shortened) : L10n.text("长期有效"))
                            }
                        }
                        Button(L10n.text("重置邀请链接"), role: .destructive) { resetInvite = true }.albumGlassButton(tint: AlbumPaper.error)
                    }
                }
            }
            if busy { ProgressView() }
            if currentAlbum.canManageMembers, membership == nil, !busy {
                Button(L10n.text("重新读取")) { Task { await load() } }.albumGlassButton()
            }
            if let albumAction {
                Section {
                    Button(albumAction.title, role: .destructive) { confirmingAction = albumAction }.albumGlassButton(tint: AlbumPaper.error)
                }
            }
        }
    }

    private var api: TwelveAPI { library.service.cloud }

    private func approvalRow(_ person: AlbumMembership.Person) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(person.name).font(.headline)
            Text(person.date, format: .dateTime.month().day().hour().minute())
                .font(.caption).foregroundStyle(AlbumPaper.muted)
            if let note = person.note, !note.isEmpty { Text(note) }
            HStack(spacing: 12) {
                Button {
                    Task { await load(["action": "approve", "id": person.id]) }
                } label: {
                    Text(L10n.text("同意")).frame(maxWidth: .infinity, minHeight: 32)
                }
                .albumGlassButton()

                Button(role: .destructive) {
                    Task { await load(["action": "deny", "id": person.id]) }
                } label: {
                    Text(L10n.text("拒绝")).frame(maxWidth: .infinity, minHeight: 32)
                }
                .albumGlassButton(tint: AlbumPaper.error)
            }
            .padding(.top, 4)
        }
    }

    private func memberRow(_ person: AlbumMembership.Person, owner: Bool, roleSettings: Bool) -> some View {
        let access = AlbumMediaAccess(serverValue: person.access)
        return HStack {
            VStack(alignment: .leading) {
                Text(person.name)
                Text((person.assistant == 1 ? L10n.text("协管员 · ") : "") + access.title)
                    .font(.caption).foregroundStyle(AlbumPaper.muted)
            }
            Spacer()
            if owner {
                Menu {
                    if roleSettings {
                        ForEach(AlbumMediaAccess.allCases, id: \.self) { permission in
                            Button {
                                Task { await load(["action": "access", "id": person.id, "access": permission.rawValue]) }
                            } label: {
                                if permission == access { Label(permission.title, systemImage: "checkmark") }
                                else { Text(permission.title) }
                            }
                        }
                        if api.server.authentication != nil {
                            Divider()
                            let op: AlbumAuthorityAction.Operation = person.assistant == 1 ? .undelegate : .delegate
                            Button(op.title) { secureAction = .init(operation: op, memberID: person.id, name: person.name) }
                            Button(L10n.text("邀请接任所有者")) { secureAction = .init(operation: .offer, memberID: person.id, name: person.name) }
                        }
                        Divider()
                    }
                    Button(L10n.text("移除成员"), role: .destructive) { remove = person }
                } label: {
                    Label(L10n.text("管理") + person.name, systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
            }
        }
    }

    private var authenticationLabel: String {
        switch api.server.authentication {
        case .feedMeBro: L10n.text("旧版认证服务")
        case .personal: L10n.text("自建认证账号")
        case nil: L10n.text("本机设备")
        }
    }

    private func load(_ action: [String: String]? = nil, quiet: Bool = false) async {
        guard currentAlbum.canManageMembers, !busy else { return }
        let ticket = UUID()
        readID = ticket
        busy = action != nil || membership == nil
        defer { if ticket == readID { busy = false } }
        do {
            if let action {
                let fresh = try await library.service.cloud.updateMembership(album.id, action)
                guard ticket == readID, !Task.isCancelled else { return }
                membership = fresh
                await library.refresh()
            } else {
                let fresh = try await library.service.cloud.membership(album.id)
                guard ticket == readID, !Task.isCancelled else { return }
                membership = fresh
            }
            if ticket == readID { failure = nil }
        } catch {
            if ticket == readID && !AlbumForegroundSync.cancelled(error) {
                if !quiet || membership == nil { failure = albumErrorMessage(error) }
                if let http = error as? AlbumHTTPError, [401, 403, 404].contains(http.status) {
                    membership = nil
                    failure = albumErrorMessage(error)
                    if http.status != 401 { await library.refresh() }
                }
            }
        }
    }
}
