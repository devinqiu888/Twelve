import PhotosUI
import SwiftUI
import UIKit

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
    @State private var invitationAction: AlbumShareView.Action?
    @State private var sharedOriginals: MediaFiles?
    @State private var preparingShare = false
    @State private var keyRevision = UUID()
    @State private var acceptance: AlbumAuthorityAction?
    @State private var previewItem: AlbumItem?
    @State private var showingSettings = false
    @State private var picker = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var failure: String?
    @State private var loadFailed = false
    @State private var showingUploadRetry = false
    @State private var refreshID = UUID()
    @State private var loadedCache = false
    @StateObject private var photoDeletion = AlbumPhotoDeletion()

    private var currentAlbum: Album { library.album(with: album.id) ?? album }
    private var listedAlbum: Album? { library.album(with: album.id) }

    private func photoAction(for item: AlbumItem) -> AlbumDestructiveAction? {
        .forPhoto(item, album: listedAlbum, capabilities: library.deletionCapabilities)
    }

    private var selectableItems: [AlbumItem] {
        currentAlbum.mediaAccess.canDownload ? items : items.filter { photoAction(for: $0) != nil }
    }

    private var selectedPhotos: [AlbumItem] {
        items.filter { batch.selection.contains($0.id) && photoAction(for: $0) != nil }
    }

    private func openMedia(_ item: AlbumItem) {
        if currentAlbum.mediaAccess.canDownload { selected = item }
        else { previewItem = item }
    }

    private func mediaMenu(_ item: AlbumItem) -> UIMenu? {
        var actions: [UIAction] = []
        if listedAlbum?.mediaAccess.canDownload == true {
            actions.append(UIAction(title: L10n.text("分享"), image: UIImage(systemName: "square.and.arrow.up")) { _ in
                Task { await shareOriginal(item) }
            })
            actions.append(UIAction(title: L10n.text("下载"), image: UIImage(systemName: "square.and.arrow.down"),
                                    attributes: batch.lastSavedID == item.id ? .disabled : []) { _ in
                guard library.album(with: album.id)?.mediaAccess.canDownload == true,
                      batch.lastSavedID != item.id else { return }
                batch.saveSingle(item, album: album.id, service: library.service, accessChanged: refreshDownloadAccess)
            })
        }
        if photoAction(for: item) != nil {
            actions.append(UIAction(title: L10n.text("删除"), image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                guard photoAction(for: item) != nil else { return }
                photoDeletion.confirm([item], albumName: currentAlbum.title)
            })
        }
        return actions.isEmpty ? nil : UIMenu(children: actions)
    }

    private func shareOriginal(_ item: AlbumItem) async {
        guard !preparingShare, listedAlbum?.mediaAccess.canDownload == true else { return }
        preparingShare = true
        defer { preparingShare = false }
        do {
            let files = try await library.service.originals(for: item, in: album.id)
            guard !Task.isCancelled, listedAlbum?.mediaAccess.canDownload == true,
                  library.path.last?.id == album.id, items.contains(where: { $0.id == item.id }),
                  selected == nil, previewItem == nil, invitationAction == nil, !showingSettings, !picker else { return }
            sharedOriginals = files
        } catch {
            if (error as? AlbumHTTPError)?.accessMayHaveChanged == true { _ = await refreshDownloadAccess() }
            if !Task.isCancelled { failure = albumErrorMessage(error) }
        }
    }

    private var uploadRetryID: UUID? {
        guard phase == .active, failure == nil, batch.notice == nil, selected == nil, previewItem == nil,
              !showingSettings, invitationAction == nil, sharedOriginals == nil, acceptance == nil else { return nil }
        return uploads.retryID
    }

    private struct SyncKey: Equatable {
        let active: Bool
        let version: String?
        let uploaded: Int
    }

    var body: some View {
        VStack(spacing: 0) {
            if loadFailed {
                Button(L10n.text("重新读取相册")) { Task { await refresh() } }
            }
            if items.isEmpty {
                ScrollView {
                    if loading { ProgressView(L10n.text("正在读取照片")) }
                    else if !loadFailed {
                        ContentUnavailableView {
                            Label(L10n.text("相册里还没有照片"), systemImage: "photo.on.rectangle.angled")
                        } description: {
                            if !currentAlbum.mediaAccess.canUpload { Text(L10n.text("好友上传后，照片和视频会出现在这里。")) }
                        } actions: {
                            if currentAlbum.mediaAccess.canUpload {
                                Button(L10n.text("添加照片或视频"), action: openPicker)
                                    .buttonStyle(.borderedProminent)
                                    .foregroundStyle(AlbumPaper.onAccent)
                                    .disabled(!uploads.remaining.isEmpty)
                            }
                        }
                    }
                }
                .refreshable { await refreshAlbum() }
            } else {
                 AlbumRemoteSelectionGrid(items: items, album: album.id, service: library.service,
                                          encryptedAlbum: currentAlbum.keyID != nil,
                                         selecting: batch.selecting,
                                         canDownload: currentAlbum.mediaAccess.canDownload,
                                         selection: batch.selection, locked: batch.status != nil,
                                         canSelect: { currentAlbum.mediaAccess.canDownload || photoAction(for: $0) != nil },
                                         open: openMedia, contextMenu: mediaMenu,
                                         failed: { failure = albumErrorMessage($0) },
                                         toggle: batch.toggle, refresh: refreshAlbum)
                    .id(keyRevision)
            }
        }
        .albumPageBackground()
        .albumMessageAlert($failure, title: L10n.text("无法完成操作"))
        .onChange(of: uploadRetryID, initial: true) { _, id in
            showingUploadRetry = id != nil
        }
        .alert(uploads.failure == nil ? L10n.text("上传已停止") : L10n.text("上传失败"),
               isPresented: $showingUploadRetry) {
            Button(L10n.text("重试剩余 %1$@ 项", String(uploads.remaining.count))) {
                library.startUploads(in: album.id)
            }
            Button(L10n.text("取消"), role: .cancel) { uploads.discard() }
        } message: {
            if let reason = uploads.failure { Text(reason) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(batch.status?.savedCountTitle ?? (batch.selecting ? (batch.selection.isEmpty ? L10n.text("选择项目") : L10n.text("已选 %1$@ 项", String(describing: batch.selection.count))) : album.title))
        .navigationBarBackButtonHidden(batch.selecting && batch.status == nil)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !batch.selecting && batch.status == nil {
                    if uploads.running {
                        Menu {
                            if currentAlbum.mediaAccess.canDownload || !selectableItems.isEmpty {
                                Button(L10n.text("选择照片和视频")) { batch.setSelecting(true) }.disabled(selectableItems.isEmpty)
                            }
                            Button(L10n.text("停止上传"), action: uploads.stop)
                        } label: { Label(L10n.text("传输操作"), systemImage: "ellipsis.circle") }
                    } else {
                        if currentAlbum.mediaAccess.canDownload || !selectableItems.isEmpty {
                            Button(L10n.text("选择照片和视频"), systemImage: "checkmark.circle") { batch.setSelecting(true) }
                                .labelStyle(.iconOnly).disabled(selectableItems.isEmpty)
                        }
                        albumActions
                    }
                } else if batch.status != nil && !uploads.running && currentAlbum.mediaAccess.canUpload {
                    addOriginal
                }
            }
            if !batch.selecting && batch.status == nil {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button(L10n.text("分享邀请"), systemImage: "square.and.arrow.up") { invitationAction = .share }
                        .labelStyle(.titleAndIcon)
                    Spacer()
                    Button(L10n.text("邀请二维码"), systemImage: "qrcode") { invitationAction = .qrCode }
                        .labelStyle(.titleAndIcon)
                }
            }
            let photos = selectedPhotos
            AlbumBatchSaveBar(batch: batch, items: selectableItems, uploads: uploads,
                              canSave: currentAlbum.mediaAccess.canDownload,
                              delete: photos.isEmpty ? nil : {
                                  photoDeletion.confirm(photos, albumName: currentAlbum.title)
                              }, canDeleteSelection: photos.count == batch.selection.count) {
                guard library.album(with: album.id)?.mediaAccess.canDownload == true else { return }
                batch.start(items, album: album.id, service: library.service, accessChanged: refreshDownloadAccess)
            }
        }
        .alert(L10n.text("保存到照片"), isPresented: Binding(get: { selected == nil && batch.notice != nil }, set: { if !$0 { batch.notice = nil } })) {
            Button(L10n.text("好"), role: .cancel) {}
        } message: { Text(batch.notice ?? "") }
        .onChange(of: currentAlbum.mediaAccess) { _, access in
            if !access.canDownload {
                selected = nil
                sharedOriginals = nil
            }
            if !access.canUpload { picker = false }
        }
        .onChange(of: library.deletedPhoto) { _, deletion in
            guard let deletion, deletion.album == album.id.zone else { return }
            refreshID = UUID()
            items.removeAll { $0.id == deletion.photo }
            Task { await refresh(quiet: true) }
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
            NavigationStack {
                AlbumAuthorityView(album: currentAlbum, api: library.service.cloud, action: action, presentedAsSheet: true) { Task { await library.refresh() } }
            }
        }
        .fullScreenCover(item: $previewItem) { item in
            MediaDetailPager(items: items, startingAt: item) { page, presentation in
                AlbumPreviewOnlyView(item: page, album: album.id, service: library.service,
                                     photoAction: photoAction(for: page), albumName: currentAlbum.title,
                                     deletePhoto: { action in try await library.delete(action, album: album.id, item: page) },
                                     presentation: presentation)
            }
        }
        .sheet(isPresented: Binding(get: { sharedOriginals != nil }, set: { if !$0 { sharedOriginals = nil } })) {
            if let sharedOriginals { MediaShareSheet(files: sharedOriginals) }
        }
        .sheet(item: $invitationAction) { action in
            AlbumShareView(album: currentAlbum, service: library.service, action: action)
        }
        .albumPhotoDeletionAlert(photoDeletion) { item in
            try await library.delete(.deletePhoto(item.id), album: album.id, item: item)
        }
        .sheet(isPresented: $showingSettings) {
            AlbumMembersView(album: currentAlbum, library: library, encryptionChanged: { keyRevision = UUID() })
        }
        .fullScreenCover(item: $selected) { item in
            MediaDetailPager(items: items, startingAt: item) { page, presentation in
                MediaDetailView(item: page, album: album.id, service: library.service, batch: batch,
                                photoAction: photoAction(for: page), albumName: currentAlbum.title,
                                deletePhoto: { action in try await library.delete(action, album: album.id, item: page) },
                                presentation: presentation, accessChanged: refreshDownloadAccess)
            }
        }
    }

    @ViewBuilder private var albumActions: some View {
        if let request = currentAlbum.handoffID {
            Button(L10n.text("接受所有权移交")) { acceptance = .init(operation: .accept, memberID: request, name: "") }
        }
        if listedAlbum?.serverMembership != nil {
            Button { showingSettings = true } label: { Label(L10n.text("相册设置"), systemImage: "gearshape") }
        }
        if currentAlbum.mediaAccess.canUpload { addOriginal }
    }

    private var addOriginal: some View {
        Button(action: openPicker) { Label(L10n.text("添加照片或视频"), systemImage: "plus") }
            .disabled(!uploads.remaining.isEmpty)
    }

    private func openPicker() {
        Task {
            do {
                try await PhotoLibraryService.authorize(.readWrite)
                if currentAlbum.mediaAccess.canUpload { picker = true }
            } catch { failure = albumErrorMessage(error) }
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
            loadFailed = false
            let changed = fresh != items
            if changed { items = fresh }
            if batch.selecting { batch.retainVisible(fresh.map(\.id)) }
            if album.id.cloudStorage == true, changed {
                library.write(fresh, key: album.id.zone)
            }
        } catch {
            if !AlbumForegroundSync.cancelled(error) && ticket == refreshID {
                if !quiet || items.isEmpty {
                    loadFailed = true
                    failure = albumErrorMessage(error)
                }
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
