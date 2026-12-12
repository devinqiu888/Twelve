import SwiftUI

struct AlbumMembersView: View {
    let album: Album
    @ObservedObject var library: AlbumLibrary
    var encryptionChanged: () -> Void = {}
    @State private var showingEncryption = false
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

    var body: some View {
        NavigationStack {
            List {
                if api.server.isHosted {
                    Section("安全") {
                        Button { showingEncryption = true } label: {
                            LabeledContent("端到端加密", value: currentAlbum.keyID == nil ? "未开启" : "已开启")
                        }
                    }
                }
                if currentAlbum.canManageMembers, let membership {
                    let ownsAlbum = membership.isOwner ?? !album.id.shared
                    Section("管理身份") {
                        LabeledContent("我的角色", value: ownsAlbum ? "相册所有者" : "协管员")
                        LabeledContent("认证方式", value: authenticationLabel)
                        if membership.isOwner == true && api.server.authentication != nil {
                            Button("验证管理员身份") { secureAction = .init(operation: .verify, memberID: "0", name: "") }
                        }
                        if ownsAlbum, let offeredTo = membership.offeredTo {
                            LabeledContent("等待接任", value: offeredTo)
                            Button("撤回移交邀请") { Task { await load(["action":"cancelOffer"]) } }
                        }
                    }
                    if !membership.requests.isEmpty {
                        Section("待审批 · " + String(membership.requests.count)) {
                            ForEach(membership.requests) { person in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(person.name).font(.headline)
                                    Text(person.date, format: .dateTime.month().day().hour().minute())
                                        .font(.caption).foregroundStyle(.secondary)
                                    if let note = person.note, !note.isEmpty { Text(note) }
                                    HStack(spacing: 24) {
                                        Button("同意") { Task { await load(["action": "approve", "id": person.id]) } }
                                        Button("拒绝", role: .destructive) { Task { await load(["action": "deny", "id": person.id]) } }
                                    }
                                    .buttonStyle(.borderless).frame(minHeight: 44)
                                }
                            }
                        }
                    }
                    Section {
                        DisclosureGroup("已加入成员 · \(membership.members.count + 1)") {
                            LabeledContent("所有者", value: ownsAlbum ? "我" : "相册所有者")
                            ForEach(membership.members) { person in
                                memberRow(person, owner: ownsAlbum, roleSettings: membership.isOwner == true)
                            }
                        }
                    }
                    if membership.isOwner == true {
                        Section("资源限制") {
                            NavigationLink("空间与上传") { AlbumStorageView(album: album, api: api) }
                            NavigationLink("同时下载限制") { AlbumDownloadSettingsView(album: album, api: api) }
                        }
                    }
                    if ownsAlbum {
                        Section("加入方式") {
                            Picker("持邀请链接的好友", selection: Binding(get: { membership.mode }, set: { mode in
                                Task { await load(["action": "mode", "mode": mode.rawValue]) }
                            })) {
                                ForEach(AlbumJoinMode.allCases) { Text($0.title).tag($0) }
                            }
                            if membership.expires != nil {
                                Menu {
                                    ForEach([1,7,30,0], id: \.self) { days in
                                        Button(days == 0 ? "长期有效" : "从现在起 \(days) 天") {
                                            Task { await load(["action":"expiry","days":String(days)]) }
                                        }
                                    }
                                } label: {
                                    LabeledContent("邀请到期", value: (membership.expires ?? 0) > 0
                                        ? Date(timeIntervalSince1970: (membership.expires ?? 0)/1000).formatted(date: .abbreviated, time: .shortened) : "长期有效")
                                }
                            }
                            Button("重置邀请链接", role: .destructive) { resetInvite = true }
                        }
                    }
                }
                if let feedback { Text(feedback) }
                if busy { ProgressView() }
                if let failure {
                    Text(failure).foregroundStyle(.red)
                    Button("重新读取") { Task { await load() } }
                }
            }
            .disabled(busy)
            .navigationTitle("相册设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(isPresented: $showingEncryption) {
                AlbumEncryptionView(album: currentAlbum, api: api) {
                    encryptionChanged()
                    await library.refresh()
                }
            }
            .sheet(item: $secureAction) { action in
                AlbumAuthorityView(album: album, api: api, action: action) {
                    feedback = action.operation == .verify ? "管理员身份已验证" : "管理员设置已更新"
                    Task { await load(); await library.refresh() }
                }
            }
            .alert("重置邀请链接？", isPresented: $resetInvite) {
                Button("取消", role: .cancel) {}
                Button("重置", role: .destructive) {
                    Task {
                        do { _ = try await api.invite(album.id, reset: true); feedback = "已生成新的邀请链接" }
                        catch { failure = albumErrorMessage(error) }
                    }
                }
            } message: { Text("之前分享的链接将失效，已加入的成员可以继续使用相册。") }
            .onChange(of: library.album(with: album.id)?.canManageMembers) { _, allowed in
                if allowed != true { dismiss() }
            }
            .onChange(of: library.album(with: album.id)?.id.shared) { _, _ in dismiss() }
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
            .confirmationDialog("从相册移除「" + (remove?.name ?? "") + "」？", isPresented: Binding(
                get: { remove != nil }, set: { if !$0 { remove = nil } }), presenting: remove) { person in
                Button("移除成员", role: .destructive) { Task { await load(["action": "remove", "id": person.id]) } }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private var api: PartyPicAPI { library.service.cloud }

    private func memberRow(_ person: AlbumMembership.Person, owner: Bool, roleSettings: Bool) -> some View {
        let access = AlbumMediaAccess(serverValue: person.access)
        return HStack {
            VStack(alignment: .leading) {
                Text(person.name)
                Text((person.assistant == 1 ? "协管员 · " : "") + access.title)
                    .font(.caption).foregroundStyle(.secondary)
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
                            Button("邀请接任所有者") { secureAction = .init(operation: .offer, memberID: person.id, name: person.name) }
                        }
                        Divider()
                    }
                    Button("移除成员", role: .destructive) { remove = person }
                } label: {
                    Label("管理" + person.name, systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
            }
        }
    }

    private var authenticationLabel: String {
        switch api.server.authentication {
        case .feedMeBro: "FeedMeBro 账号"
        case .personal: "自建认证账号"
        case nil: "本机设备"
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
                membership = try await library.service.cloud.updateMembership(album.id, action)
                await library.refresh()
            } else {
                let fresh = try await library.service.cloud.membership(album.id)
                guard ticket == readID, !Task.isCancelled else { return }
                membership = fresh
            }
            failure = nil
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
