import SwiftUI

struct AlbumStorageLimits: Codable {
    var quotaMiB: Int
    var photoMiB: Int
    var videoMiB: Int
    var liveMiB: Int
    let ceilingMiB: Int
    let storedBytes: Int64
    let reservedBytes: Int64
}

extension PartyPicAPI {
    func albumStorage(_ album: Album.ID, saving limits: AlbumStorageLimits? = nil) async throws -> AlbumStorageLimits {
        try await call(AlbumStorageLimits.self, album.zone + "/storage",
                       method: limits == nil ? "GET" : "PATCH", body: limits.map { try JSONEncoder().encode($0) })
    }
}

struct AlbumStorageView: View {
    let album: Album
    let api: PartyPicAPI
    @State private var limits: AlbumStorageLimits?
    @State private var quota = ""
    @State private var photo = ""
    @State private var video = ""
    @State private var live = ""
    @FocusState private var editing: Bool
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Form {
            if let current = limits {
                Section("存储用量") {
                    LabeledContent("已保存", value: bytes(current.storedBytes))
                    LabeledContent("上传中预留", value: bytes(current.reservedBytes))
                    LabeledContent("剩余可用", value: bytes(max(0, Int64(current.quotaMiB) * 1048576 - current.storedBytes - current.reservedBytes)))
                    LabeledContent("服务分配的上限", value: bytes(Int64(current.ceilingMiB) * 1048576))
                }
                Section {
                    amount("相册容量", $quota)
                    amount("每张照片", $photo)
                    amount("每个视频", $video)
                    amount("每张实况照片", $live)
                } header: { Text("上传限制（MiB）") } footer: {
                    Text("照片最多 100 MiB，视频最多 1024 MiB。实况按原图和配对视频合计，最多 1124 MiB。降低限额后，已保存的原件仍可访问。")
                }
                Button("保存限制") {
                    guard let draft else { return }
                    editing = false
                    Task { await load(saving: draft) }
                }
                .disabled(draft == nil)
            }
            if busy { ProgressView() }
            if let message { Text(message) }
            if !busy && limits == nil { Button("重新读取") { Task { await load() } } }
        }
        .disabled(busy)
        .navigationTitle("空间与上传").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if editing {
                HStack {
                    Spacer()
                    Button("完成输入") { editing = false }
                        .frame(minHeight: 44)
                }
                .padding(.horizontal)
                .background(.bar)
            }
        }
        .task { await load() }
    }
    private var draft: AlbumStorageLimits? {
        guard var result = limits,
              let capacity = Int(quota), (1...result.ceilingMiB).contains(capacity),
              let image = Int(photo), (1...100).contains(image),
              let movie = Int(video), (1...1024).contains(movie),
              let pair = Int(live), (1...1124).contains(pair) else { return nil }
        result.quotaMiB = capacity
        result.photoMiB = image
        result.videoMiB = movie
        result.liveMiB = pair
        return result
    }

    private func amount(_ title: String, _ value: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: value)
                .focused($editing)
                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
        }
    }
    private func bytes(_ size: Int64) -> String { ByteCountFormatter.string(fromByteCount: size, countStyle: .binary) }
    private func load(saving changes: AlbumStorageLimits? = nil) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let saved = try await api.albumStorage(album.id, saving: changes)
            limits = saved
            quota = String(saved.quotaMiB)
            photo = String(saved.photoMiB)
            video = String(saved.videoMiB)
            live = String(saved.liveMiB)
            message = changes == nil ? nil : "限制已保存"
        } catch { if !Task.isCancelled { message = albumErrorMessage(error) } }
    }
}
