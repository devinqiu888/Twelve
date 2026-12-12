import SwiftUI

enum PartyPicSample {
    @MainActor static let saves = AlbumBatchSave()
    static let album = Album.ID(zone: "offline-sample", owner: "local", shared: false)
    static let files = ["partypic-harbor.jpg", "partypic-sunset.jpg", "partypic-ridge.jpg", "partypic-harbor-film.mp4"]

    static func resource(_ name: String) throws -> URL {
        let path = name as NSString
        guard files.contains(name), let url = Bundle.main.url(forResource: path.deletingPathExtension, withExtension: path.pathExtension)
        else { throw AlbumError.invalidMedia }
        return url
    }
    static func items() throws -> [AlbumItem] {
        try files.map { name in
            let video = name.hasSuffix(".mp4")
            let cover = try resource(video ? files[0] : name)
            return try AlbumItem(sample: name, kind: video ? .video : .photo, preview: Data(contentsOf: cover))
        }
    }
    static func original(_ item: AlbumItem) throws -> MediaFiles {
        let src = try resource(item.id)
        let dir = try MediaFiles.makeFolder()
        let files = MediaFiles(folder: dir, kind: item.kind, original: dir.appendingPathComponent(src.lastPathComponent), paired: nil)
        try FileManager.default.copyItem(at: src, to: files.original)
        return files
    }
}

struct SampleAlbumView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var batch = PartyPicSample.saves
    @State private var items: [AlbumItem] = []
    @State private var detail: AlbumItem?
    @State private var failure: String?
    private let service = AlbumService(cloud: PartyPicAPI(server: .hosted), localSample: true)

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("周末山海 · Weekend Postcards").font(.title2.bold()).padding(.horizontal)
                Text("离线示例：轻点预览，或多选保存。无需邀请码，不会连接正式相册。")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal)
                if let failure { Text(failure).foregroundStyle(.red).padding() }
                AlbumRemoteSelectionGrid(items: items, album: PartyPicSample.album, service: service,
                    encryptedAlbum: false, selecting: batch.selecting, canDownload: true, selection: batch.selection,
                    locked: batch.status != nil, open: { detail = $0 }, failed: { failure = $0.localizedDescription },
                    toggle: batch.toggle, refresh: load)
            }
            .navigationTitle("示例相册 · Sample Album").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if !batch.selecting && batch.status == nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("选择", systemImage: "checkmark.circle") { batch.setSelecting(true) }
                            .accessibilityIdentifier("sample.select")
                    }
                }
                AlbumBatchSaveBar(batch: batch, items: items) {
                    batch.start(items, album: PartyPicSample.album, service: service) { true }
                }
            }
            .task { await load() }
            .sheet(item: $detail) { item in
                MediaDetailView(item: item, album: PartyPicSample.album, service: service, batch: batch) { true }
            }
            .alert("保存到照片", isPresented: Binding(get: { detail == nil && batch.notice != nil }, set: { if !$0 { batch.notice = nil } })) {
                Button("好") { batch.notice = nil }
            } message: { Text(batch.notice ?? "") }
        }
    }
    private func load() async {
        do { items = try PartyPicSample.items(); failure = nil }
        catch { failure = error.localizedDescription }
    }
}

struct SampleAlbumButton: View {
    @State private var presented = false
    var body: some View {
        Button { presented = true } label: {
            Label("体验示例相册 · Explore Sample Album", systemImage: "photo.on.rectangle.angled")
                .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
        }
        .accessibilityIdentifier("sample.open")
        .fullScreenCover(isPresented: $presented) { SampleAlbumView() }
    }
}
