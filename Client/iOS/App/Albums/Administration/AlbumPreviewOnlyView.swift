import SwiftUI

struct AlbumPreviewOnlyView: View {
    let item: AlbumItem
    let album: Album.ID
    let service: AlbumService
    @Environment(\.dismiss) private var dismiss
    @State private var preview: UIImage?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Group {
                if let preview {
                    Image(uiImage: preview).resizable().scaledToFit().accessibilityLabel(item.filename)
                } else if loading { ProgressView() }
                else { ContentUnavailableView("暂无预览图", systemImage: "photo") }
            }
            .navigationTitle("照片预览").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task {
                if let data = await service.thumbnail(item, album: album) { preview = UIImage(data: data) }
                loading = false
            }
        }
    }
}
