import CloudKit
import PhotosUI
import SwiftUI

struct AlbumView: View {
    let album: Album
    @ObservedObject var library: AlbumLibrary
    @EnvironmentObject private var lifecycle: AlbumSceneLifecycle
    private var phase: ScenePhase { lifecycle.phase }
    @State private var items: [AlbumItem] = []
    @State private var loading = true
    @StateObject private var batch = AlbumBatchSave()
    @State private var selected: AlbumItem?
    @State private var sharing = false
    @State private var showingEncryption = false
    @State private var keyRevision = UUID()
    @State private var acceptance: AlbumAuthorityAction?
    @State private var previewItem: AlbumItem?
    @State private var managingMembers = false
    @State private var picker = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var pending: [Upload] = []
    @State private var sending = false
    @State private var failure: String?
    @State private var loadError: String?
    @State private var refreshID = UUID()
    @State private var loadedCache = false

    private struct Upload {
        let asset: String
        let id = UUID()
    }

    private var currentAlbum: Album { library.album(with: album.id) ?? album }
    private struct SyncKey: Equatable {
        let active: Bool
        let version: String?
    }

    @ViewBuilder private var notices: some View {
        if let loadError {
            Text(loadError).foregroundStyle(.secondary)
            Button("重新读取相册") { Task { await refresh() } }
        }
        if let failure { Text(failure).foregroundStyle(.secondary) }
        if sending {
            ProgressView("正在添加，还剩 \(pending.count) 项")
        } else if !pending.isEmpty {
            HStack {
                Button("重试剩余 \(pending.count) 项") { Task { await send() } }
                Spacer()
                Button("取消") { pending = []; failure = nil }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if album.id.cloudStorage == true && library.service.cloud.server.isHosted {
                Button { showingEncryption = true } label: {
                    Label(currentAlbum.keyID == nil ? "端到端加密设置" : "端到端加密 · 设备授权", systemImage:"lock.shield")
                }
            }
            notices
            if items.isEmpty {
                ScrollView {
                    if loading { ProgressView("正在读取照片") }
                    else if loadError == nil {
                        ContentUnavailableView("相册里还没有照片", systemImage: "photo.on.rectangle.angled",
                                               description: Text(currentAlbum.mediaAccess.canUpload ? "点右上角的加号，放入第一张照片或视频。" : "好友上传后，照片和视频会出现在这里。"))
                    }
                }
                .refreshable { await refreshAlbum() }
            } else {
                 AlbumRemoteSelectionGrid(items: items, album: album.id, service: library.service,
                                          encryptedAlbum: currentAlbum.keyID != nil,
                                         selecting: batch.selecting && currentAlbum.mediaAccess.canDownload,
                                         canDownload: currentAlbum.mediaAccess.canDownload,
                                         selection: batch.selection, locked: batch.status != nil,
                                         open: { item in
                                             if currentAlbum.mediaAccess.canDownload { selected = item }
                                             else { previewItem = item }
                                         }, failed: { failure = albumErrorMessage($0) },
                                         toggle: batch.toggle, refresh: refreshAlbum)
                     .id(keyRevision)
            }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(batch.status?.savedCountTitle ?? (batch.selecting ? (batch.selection.isEmpty ? "选择项目" : "已选 \(batch.selection.count) 项") : album.title))
        .navigationBarBackButtonHidden(batch.selecting && batch.status == nil)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !batch.selecting {
                    if currentAlbum.mediaAccess.canDownload {
                        Button("选择照片和视频", systemImage: "checkmark.circle") {
                            batch.setSelecting(true)
                        }
                        .labelStyle(.iconOnly)
                        .disabled(items.isEmpty)
                    }
                    albumActions
                }
            }
            AlbumBatchSaveBar(batch: batch, items: items) {
                batch.start(items, album: album.id, service: library.service, accessChanged: refreshDownloadAccess)
            }
        }
        .tint(nil)
        .alert("保存到照片", isPresented: Binding(get: { batch.notice != nil }, set: { if !$0 { batch.notice = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(batch.notice ?? "") }
        .onChange(of: currentAlbum.mediaAccess) { _, access in
            if !access.canDownload { batch.revokeAccess(); selected = nil }
            if !access.canUpload { picker = false; pending = [] }
        }
        .onChange(of: currentAlbum.handoffID) { _, _ in acceptance = nil }
        .onDisappear { batch.stop() }
        .photosPicker(isPresented: $picker, selection: $picks, matching: .any(of: [.images, .videos]),
                      preferredItemEncoding: .current, photoLibrary: .shared())
        .onChange(of: picks) { _, value in
            guard !value.isEmpty else { return }
            picks = []
            pending = value.compactMap { $0.itemIdentifier.map(Upload.init(asset:)) }
            let omitted = pending.count < value.count
            Task {
                await send()
                if omitted { failure = [failure, AlbumError.selectAgain.localizedDescription].compactMap { $0 }.joined(separator: "\n") }
            }
        }
        .task(id: SyncKey(active: phase == .active, version: currentAlbum.mediaVersion)) {
            guard phase == .active else { return }
            if !loadedCache {
                if album.id.cloudStorage == true { items = library.read(album.id.zone) ?? [] }
                loadedCache = true
            }
            if album.id.cloudStorage == true {
                // Older instances lack the lightweight version hint. Reconcile those directly.
                let interval: Duration = currentAlbum.mediaVersion == nil ? .seconds(3) : .seconds(45)
                await AlbumForegroundSync.run(every: interval) { first in await refresh(quiet: !first) }
            } else { await refresh() }
        }
        .sheet(item: $acceptance) { action in
            AlbumAuthorityView(album: currentAlbum, api: library.service.cloud, action: action) { Task { await library.refresh() } }
        }
        .sheet(item: $previewItem) { item in AlbumPreviewOnlyView(item: item, album: album.id, service: library.service) }
        .sheet(isPresented: $sharing) { AlbumShareView(album: currentAlbum, service: library.service) }
        .sheet(isPresented:$showingEncryption) {
            AlbumEncryptionView(album:currentAlbum,api:library.service.cloud) {
                keyRevision = UUID(); await library.refresh()
            }
        }
        .sheet(isPresented: $managingMembers) { AlbumMembersView(album: currentAlbum, library: library) }
        .sheet(item: $selected) { item in
            MediaDetailView(item: item, album: album.id, service: library.service, accessChanged: refreshDownloadAccess)
        }
    }

    @ViewBuilder private var albumActions: some View {
        Button { sharing = true } label: { Label("分享相册", systemImage: "square.and.arrow.up") }
        if let request = currentAlbum.handoffID {
            Button("接受所有权移交") { acceptance = .init(operation: .accept, memberID: request, name: "") }
        }
        if currentAlbum.canManageMembers {
            Button { managingMembers = true } label: { Label("相册管理", systemImage: "gearshape") }
        }
        if currentAlbum.mediaAccess.canUpload {
            Button {
                Task {
                    do {
                        try await PhotoLibraryService.authorize(.readWrite)
                        if currentAlbum.mediaAccess.canUpload { picker = true }
                    } catch { failure = albumErrorMessage(error) }
                }
            } label: { Label("添加原件", systemImage: "plus") }
            .disabled(sending || !pending.isEmpty)
        }
    }

    private func refreshAlbum() async {
        if album.id.cloudStorage == true { await library.refresh() }
        await refresh()
    }

    private func refreshDownloadAccess() async -> Bool {
        await library.refresh()
        return library.album(with: album.id)?.mediaAccess.canDownload == true
    }

    private func refresh(quiet: Bool = false) async {
        let ticket = UUID()
        refreshID = ticket
        defer { if refreshID == ticket { loading = false } }
        do {
            let fresh = try await library.service.items(in: album.id)
            guard ticket == refreshID, !Task.isCancelled, library.path.last?.id == album.id else { return }
            loadError = nil
            let changed = fresh != items
            if changed { items = fresh }
            if batch.selecting { batch.retainVisible(fresh.map(\.id)) }
            if album.id.cloudStorage == true, changed {
                library.write(fresh, key: album.id.zone)
            }
        } catch {
            if !AlbumForegroundSync.cancelled(error) && ticket == refreshID {
                if !quiet || items.isEmpty { loadError = albumErrorMessage(error) }
                let httpStatus = (error as? AlbumHTTPError)?.status ?? 0
                let cloudCode = (error as? CKError)?.code
                if [403, 404].contains(httpStatus) || cloudCode == .permissionFailure || cloudCode == .zoneNotFound || cloudCode == .userDeletedZone {
                    items = []
                    batch.retainVisible([])
                    if album.id.cloudStorage == true { library.write(items, key: album.id.zone) }
                    await library.refresh()
                }
            }
        }
    }

    private func send() async {
        guard !sending, currentAlbum.mediaAccess.canUpload else { return }
        sending = true
        failure = nil
        defer { sending = false }
        while let next = pending.first, currentAlbum.mediaAccess.canUpload, library.path.last?.id == album.id {
            do {
                let (files, thumbnail) = try await PhotoLibraryService.prepare(assetID: next.asset, itemID: next.id)
                defer { files.discard() }
                guard currentAlbum.mediaAccess.canUpload, library.path.last?.id == album.id else { return }
                library.markPhotoSeen(album: album.id.zone, id: next.id.uuidString)
                let item = try await library.service.upload(files, thumbnail: thumbnail, to: album.id, itemID: next.id.uuidString)
                guard library.path.last?.id == album.id else { return }
                refreshID = UUID()
                loading = false
                items.removeAll { $0.id == item.id }
                items.insert(item, at: 0)
                if album.id.cloudStorage == true { library.write(items, key: album.id.zone) }
                pending.removeAll { $0.id == next.id }
            } catch {
                if !AlbumForegroundSync.cancelled(error) { failure = albumErrorMessage(error) }
                if (error as? AlbumHTTPError)?.accessMayHaveChanged == true { await library.refresh() }
                return
            }
        }
        if library.path.last?.id == album.id { await refresh() }
    }
}
