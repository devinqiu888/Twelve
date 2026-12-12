import AVKit
import ImageIO
import SwiftUI

struct MediaDetailView: View {
    let item: AlbumItem
    let album: Album.ID
    let service: AlbumService
    @ObservedObject var batch: AlbumBatchSave
    let accessChanged: @MainActor () async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var preview: Data?
    @State private var originalRead: Task<MediaFiles, Error>?
    @State private var player: AVPlayer?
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
    private var saved: Bool { batch.lastSavedID == item.id }
    @State private var visible = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Spacer()
                if let player { VideoPlayer(player: player).aspectRatio(4/3, contentMode: .fit) }
                else if item.kind == .livePhoto { liveSurface }
                else if let still { Image(uiImage: still).resizable().scaledToFit() }
                else {
                    VStack {
                        if let image = (preview ?? item.thumbnail).flatMap(UIImage.init(data:)) {
                            Button { Task { await useOriginal(.display) } } label: {
                                Image(uiImage: image).resizable().scaledToFit()
                            }
                            .buttonStyle(.plain)
                            .accessibilityHidden(true)
                        }
                        if action == nil {
                            Button(item.kind == .video ? "播放原视频" : "查看原图",
                                   systemImage: item.kind == .video ? "play" : "arrow.down.circle") {
                                Task { await useOriginal(.display) }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .disabled(action != nil)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sheet(item: $panel) { panel in
                switch panel {
                case .info: MediaInfoView(item: item)
                case .share(let files): MediaShareSheet(files: files)
                }
            }
            .navigationTitle(item.kind.label).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    if let state = batch.status {
                        TransferCountTitle(direction: .download, title: state.savedCountTitle, phase: state.writing ? "正在存入照片" : "正在下载",
                                           fraction: state.item == nil || state.waiting ? nil : state.overallProgress)
                    } else if action != nil || readingOriginal {
                        transferIndicator
                    } else {
                        Menu {
                            Button("分享原件", systemImage: "square.and.arrow.up") { Task { await useOriginal(.share) } }
                            Button(saved ? "已保存到照片" : "保存到照片", systemImage: saved ? "checkmark" : "square.and.arrow.down") {
                                batch.saveSingle(item, album: album, service: service, accessChanged: accessChanged)
                            }.disabled(saved)
                            Button("信息", systemImage: "info.circle") { panel = .info }
                        } label: {
                            Label("更多操作", systemImage: "ellipsis")
                        }
                    }
                }
            }
            .alert(message == nil ? "保存到照片" : "无法完成操作", isPresented: Binding(
                get: { message != nil || batch.notice != nil }, set: { if !$0 { message = nil; batch.notice = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(message ?? batch.notice ?? "") }
        }
        .task { preview = await service.thumbnail(item, album: album) }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            player?.pause()
            player = nil
            originalRead?.cancel()
            originalRead = nil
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
        if waitingForDownload { return "等待下载" }
        if readingOriginal { return "正在下载" }
        return action == .share ? "正在准备分享" : "正在准备"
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
                LivePhotoPressView(label: "实况照片", autoplaysOnOpen: true, showsInlineSpinner: false, playbackAllowed: panel == nil,
                                   originals: readOriginals) { error in
                    message = albumErrorMessage(error)
                }
            }
            .overlay(alignment: .topLeading) {
                Label("按住播放", systemImage: "livephoto")
                    .font(.caption.weight(.medium)).foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.black.opacity(0.6), in: Capsule()).padding(8)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }

    private func readOriginals() async throws -> MediaFiles {
        if let originalRead { return try await originalRead.value }
        message = nil
        fraction = 0
        let read = Task {
            try await service.originals(for: item, in: album, waiting: { waiting in
                Task { @MainActor in if visible { waitingForDownload = waiting } }
            }) { value in
                Task { @MainActor in
                    if visible && value > fraction { fraction = value }
                }
            }
        }
        originalRead = read
        readingOriginal = true
        defer { readingOriginal = false; waitingForDownload = false }
        do { return try await read.value }
        catch {
            originalRead = nil
            if (error as? AlbumHTTPError)?.accessMayHaveChanged == true { _ = await accessChanged() }
            throw error
        }
    }

    private func useOriginal(_ request: Action) async {
        guard action == nil else { return }
        action = request
        message = nil
        defer { action = nil }
        do {
            let originals = try await readOriginals()
            guard visible else { return }
            fraction = 1
            if request == .share {
                panel = .share(originals)
            } else if item.kind == .video {
                player = AVPlayer(url: originals.original)
                player?.play()
            } else if item.kind == .photo {
                still = try await Task.detached {
                    guard let source = CGImageSourceCreateWithURL(originals.original as CFURL, nil),
                          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: 4096
                          ] as CFDictionary) else { throw AlbumError.invalidMedia }
                    return UIImage(cgImage: image)
                }.value
            }
        } catch { message = albumErrorMessage(error) }
    }
}
