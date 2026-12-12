import AVKit
import ImageIO
import SwiftUI

struct MediaDetailView: View {
    let item: AlbumItem
    let album: Album.ID
    let service: AlbumService
    @ObservedObject var batch: AlbumBatchSave
    var photoAction: AlbumDestructiveAction? = nil
    var albumName = ""
    var deletePhoto: ((AlbumDestructiveAction) async throws -> Void)? = nil
    @ObservedObject var presentation: MediaDetailPresentation
    let accessChanged: @MainActor () async -> Bool
    @State private var preview: Data?
    @State private var still: UIImage?
    private enum Action { case display, share }
    private enum Panel: Identifiable {
        case info, share(MediaFiles)
        var id: Int { if case .info = self { return 0 }; return 1 }
    }
    @State private var action: Action?
    @State private var panel: Panel?
    @State private var waitingForDownload = false
    @State private var readingOriginal = false
    @State private var fraction = 0.0
    @State private var message: String?
    @StateObject private var photoDeletion = AlbumPhotoDeletion()
    private var saved: Bool { batch.lastSavedID == item.id }

    var body: some View {
        Group {
            if let player = presentation.player { VideoPlayer(player: player) }
            else if item.kind == .livePhoto { liveSurface }
            else if let still {
                MediaDetailImage(image: still, accessibilityLabel: item.filename, presentation: presentation)
            } else {
                let image = (preview ?? item.thumbnail).flatMap(UIImage.init(data:))
                Color.clear.overlay {
                    if let image {
                        Button { Task { await useOriginal(.display) } } label: {
                            Image(uiImage: image).resizable().scaledToFit()
                        }
                        .buttonStyle(.plain)
                        .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .bottom) {
                    if action == nil && presentation.isCurrent {
                        Button(item.kind == .video ? L10n.text("播放原视频") : L10n.text("查看原图"),
                               systemImage: item.kind == .video ? "play" : "arrow.down.circle") {
                            Task { await useOriginal(.display) }
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .tint(AlbumPaper.accent)
                        .foregroundStyle(AlbumPaper.onAccent)
                        .padding(.bottom, 20)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .overlay(alignment: .topLeading) {
            if presentation.isCurrent {
                actions
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
            }
        }
        .tint(AlbumPaper.ink)
        .allowsHitTesting(presentation.isCurrent)
        .accessibilityHidden(!presentation.isCurrent)
        .sheet(item: $panel) { panel in
            switch panel {
            case .info: MediaInfoView(item: item)
            case .share(let files): MediaShareSheet(files: files)
            }
        }
        .albumPhotoDeletionAlert(photoDeletion) { photo in
            guard let deletePhoto else { throw CancellationError() }
            try await deletePhoto(.deletePhoto(photo.id))
        }
        .alert(message == nil ? L10n.text("保存到照片") : L10n.text("无法完成操作"), isPresented: Binding(
            get: { presentation.isCurrent && (message != nil || batch.notice != nil) },
            set: { if !$0 && presentation.isCurrent { message = nil; batch.notice = nil } })) {
            Button(L10n.text("好"), role: .cancel) {}
        } message: { Text(message ?? batch.notice ?? "") }
        .task(id: item.thumbnail) { preview = await service.thumbnail(item, album: album) }
        .onChange(of: presentation.canPlay) { _, allowed in
            if !allowed {
                action = nil
                readingOriginal = false
                waitingForDownload = false
                if !presentation.isCurrent {
                    panel = nil
                    message = nil
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if let state = batch.status {
            TransferCountTitle(direction: .download, title: state.savedCountTitle,
                               phase: state.writing ? L10n.text("正在存入照片") : L10n.text("正在下载"),
                               fraction: state.item == nil || state.waiting ? nil : state.overallProgress)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .mediaControlBackground(in: Capsule())
        } else if action != nil || readingOriginal {
            transferIndicator
                .frame(width: 44, height: 44)
                .mediaControlBackground(in: Circle())
        } else {
            Menu {
                Button(L10n.text("分享原件"), systemImage: "square.and.arrow.up") { Task { await useOriginal(.share) } }
                Button(saved ? L10n.text("已保存到照片") : L10n.text("保存到照片"), systemImage: saved ? "checkmark" : "square.and.arrow.down") {
                    guard presentation.isCurrent else { return }
                    batch.saveSingle(item, album: album, service: service, accessChanged: accessChanged)
                }.disabled(saved)
                Button(L10n.text("信息"), systemImage: "info.circle") {
                    if presentation.isCurrent { panel = .info }
                }
                if let photoAction {
                    Button(photoAction.title, systemImage: "trash", role: .destructive) {
                        guard presentation.isCurrent else { return }
                        photoDeletion.confirm([item], albumName: albumName)
                    }
                }
            } label: {
                MediaMoreButtonLabel()
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var transferIndicator: some View {
        if readingOriginal, !waitingForDownload, (item.components?["original"]?.size ?? 0) > 0 {
            let value = min(1, max(0, fraction))
            TransferProgressRing(direction: .download, fraction: value)
                .frame(width: 26, height: 26)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(transferTitle)
                .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
        } else {
            TransferProgressRing(direction: .download, fraction: nil)
                .frame(width: 26, height: 26)
                .accessibilityLabel(transferTitle)
        }
    }

    private var transferTitle: String {
        if waitingForDownload { return L10n.text("等待下载") }
        if readingOriginal { return L10n.text("正在下载") }
        return action == .share ? L10n.text("正在准备分享") : L10n.text("正在准备")
    }

    private var liveSurface: some View {
        let image = (preview ?? item.thumbnail).flatMap(UIImage.init(data:))
        let size = image?.size ?? CGSize(width: 3, height: 4)
        return Color.clear.aspectRatio(size.width / max(1, size.height), contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFit() }
                else { Image(systemName: "livephoto").font(.largeTitle).foregroundStyle(.secondary) }
            }
            .accessibilityHidden(true)
            .overlay {
                if presentation.canPlay {
                    LivePhotoPressView(label: L10n.text("实况照片"), showsInlineSpinner: false,
                                       playbackAllowed: panel == nil, originals: readOriginals) { error in
                        if presentation.canPlay { message = albumErrorMessage(error) }
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                Label(L10n.text("按住播放"), systemImage: "livephoto")
                    .font(.caption.weight(.medium)).foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.black.opacity(0.6), in: Capsule()).padding(8)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }

    private func readOriginals() async throws -> MediaFiles {
        guard presentation.canPlay else { throw CancellationError() }
        if let originalRead = presentation.originalRead { return try await originalRead.value }
        let request = presentation.playbackGeneration
        message = nil
        fraction = 0
        let read = Task {
            try await service.originals(for: item, in: album, waiting: { waiting in
                Task { @MainActor in if presentation.canPlay && presentation.playbackGeneration == request { waitingForDownload = waiting } }
            }) { value in
                Task { @MainActor in
                    if presentation.canPlay && presentation.playbackGeneration == request && value > fraction { fraction = value }
                }
            }
        }
        presentation.originalRead = read
        readingOriginal = true
        defer {
            if presentation.playbackGeneration == request {
                readingOriginal = false
                waitingForDownload = false
            }
        }
        do { return try await read.value }
        catch {
            if presentation.playbackGeneration == request { presentation.originalRead = nil }
            if (error as? AlbumHTTPError)?.accessMayHaveChanged == true { _ = await accessChanged() }
            throw error
        }
    }

    private func useOriginal(_ request: Action) async {
        guard presentation.canPlay, action == nil else { return }
        let generation = presentation.playbackGeneration
        action = request
        message = nil
        defer { if presentation.playbackGeneration == generation { action = nil } }
        do {
            let originals = try await readOriginals()
            guard presentation.canPlay, presentation.playbackGeneration == generation else { return }
            fraction = 1
            if request == .share {
                panel = .share(originals)
            } else if item.kind == .video {
                let player = AVPlayer(url: originals.original)
                presentation.player = player
                player.play()
            } else if item.kind == .photo {
                let image = try await Task.detached {
                    guard let source = CGImageSourceCreateWithURL(originals.original as CFURL, nil),
                          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: 4096
                          ] as CFDictionary) else { throw AlbumError.invalidMedia }
                    return UIImage(cgImage: image)
                }.value
                if presentation.canPlay && presentation.playbackGeneration == generation { still = image }
            }
        } catch {
            if presentation.canPlay && presentation.playbackGeneration == generation { message = albumErrorMessage(error) }
        }
    }
}
