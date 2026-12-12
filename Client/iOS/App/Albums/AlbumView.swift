import PhotosUI
import SwiftUI

struct AlbumView: View {
    let album: Album
    @ObservedObject var library: AlbumLibrary
    @EnvironmentObject private var lifecycle: AlbumSceneLifecycle
    private var phase: ScenePhase { lifecycle.phase }
    @State private var items: [AlbumItem] = []
    @State private var loading = true
    @ObservedObject private var batch: AlbumBatchSave
    @ObservedObject private var uploads: AlbumUploads

    init(album: Album, library: AlbumLibrary) {
        self.album = album
        self.library = library
        let jobs = library.transfers(for: album.id)
        self.batch = jobs.saves
        self.uploads = jobs.uploads
    }
    @State private var selected: AlbumItem?
    @State private var sharing = false
    @State private var keyRevision = UUID()
    @State private var acceptance: AlbumAuthorityAction?
    @State private var previewItem: AlbumItem?
    @State private var showingSettings = false
    @State private var picker = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var failure: String?
    @State private var loadError: String?
    @State private var refreshID = UUID()
    @State private var loadedCache = false

    private var currentAlbum: Album { library.album(with: album.id) ?? album }
    private struct SyncKey: Equatable {
        let active: Bool
        let version: String?
        let uploaded: Int
    }

    @ViewBuilder private var notices: some View {
        if let loadError {
            Text(loadError).foregroundStyle(.secondary)
            Button("重新读取相册") { Task { await refresh() } }
        }
        if let failure { Text(failure).foregroundStyle(.secondary) }
        if let error = uploads.failure { Text(error).foregroundStyle(.secondary) }
        if !uploads.running, !uploads.remaining.isEmpty {
            HStack {
                Button("重试剩余 \(uploads.remaining.count) 项") { library.startUploads(in: album.id) }
                Spacer()
                Button("取消") { uploads.discard() }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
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
                if !batch.selecting && batch.status == nil {
                    if uploads.running {
                        Menu {
                            if currentAlbum.mediaAccess.canDownload {
                                Button("选择照片和视频") { batch.setSelecting(true) }.disabled(items.isEmpty)
                            }
                            Button("停止上传", action: uploads.stop)
                        } label: { Label("传输操作", systemImage: "ellipsis.circle") }
                    } else {
                        if currentAlbum.mediaAccess.canDownload {
                            Button("选择照片和视频", systemImage: "checkmark.circle") { batch.setSelecting(true) }
                                .labelStyle(.iconOnly).disabled(items.isEmpty)
                        }
                        albumActions
                    }
                } else if batch.status != nil && !uploads.running && currentAlbum.mediaAccess.canUpload {
                    addOriginal
                }
            }
            AlbumBatchSaveBar(batch: batch, items: items, uploads: uploads) {
                batch.start(items, album: album.id, service: library.service, accessChanged: refreshDownloadAccess)
            }
        }
        .tint(nil)
        .alert("保存到照片", isPresented: Binding(get: { selected == nil && batch.notice != nil }, set: { if !$0 { batch.notice = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(batch.notice ?? "") }
        .onChange(of: currentAlbum.mediaAccess) { _, access in
            if !access.canDownload { selected = nil }
            if !access.canUpload { picker = false }
        }
        .onChange(of: currentAlbum.handoffID) { _, _ in acceptance = nil }
        .photosPicker(isPresented: $picker, selection: $picks, matching: .any(of: [.images, .videos]),
                      preferredItemEncoding: .current, photoLibrary: .shared())
        .onChange(of: picks) { _, value in
            guard !value.isEmpty else { return }
            picks = []
            let assets = value.compactMap(\.itemIdentifier)
            failure = assets.count < value.count ? AlbumError.selectAgain.localizedDescription : nil
            uploads.enqueue(assets)
            library.startUploads(in: album.id)
        }
        .task(id: SyncKey(active: phase == .active, version: currentAlbum.mediaVersion, uploaded: uploads.revision)) {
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
        .sheet(isPresented: $showingSettings) {
            AlbumMembersView(album: currentAlbum, library: library, encryptionChanged: { keyRevision = UUID() })
        }
        .sheet(item: $selected) { item in
            MediaDetailView(item: item, album: album.id, service: library.service, batch: batch, accessChanged: refreshDownloadAccess)
        }
    }

    @ViewBuilder private var albumActions: some View {
        Button { sharing = true } label: { Label("分享相册", systemImage: "square.and.arrow.up") }
        if let request = currentAlbum.handoffID {
            Button("接受所有权移交") { acceptance = .init(operation: .accept, memberID: request, name: "") }
        }
        if currentAlbum.canManageMembers || library.service.cloud.server.isHosted {
            Button { showingSettings = true } label: { Label("相册设置", systemImage: "gearshape") }
        }
        if currentAlbum.mediaAccess.canUpload { addOriginal }
    }

    private var addOriginal: some View {
        Button {
            Task {
                do {
                    try await PhotoLibraryService.authorize(.readWrite)
                    if currentAlbum.mediaAccess.canUpload { picker = true }
                } catch { failure = albumErrorMessage(error) }
            }
        } label: { Label("添加原件", systemImage: "plus") }
        .disabled(!uploads.remaining.isEmpty)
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
                if [403, 404].contains(httpStatus) {
                    items = []
                    batch.retainVisible([])
                    if album.id.cloudStorage == true { library.write(items, key: album.id.zone) }
                    await library.refresh()
                }
            }
        }
    }

}
