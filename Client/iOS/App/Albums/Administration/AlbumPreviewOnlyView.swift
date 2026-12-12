import SwiftUI

struct AlbumPreviewOnlyView: View {
    let item: AlbumItem
    let album: Album.ID
    let service: AlbumService
    var photoAction: AlbumDestructiveAction? = nil
    var albumName = ""
    var deletePhoto: ((AlbumDestructiveAction) async throws -> Void)? = nil
    @ObservedObject var presentation: MediaDetailPresentation
    @State private var preview: UIImage?
    @State private var loading = true
    @StateObject private var photoDeletion = AlbumPhotoDeletion()

    var body: some View {
        Group {
            if let preview {
                MediaDetailImage(image: preview, accessibilityLabel: item.filename, presentation: presentation)
            } else if loading { ProgressView() }
            else { ContentUnavailableView(L10n.text("暂无预览图"), systemImage: "photo") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .overlay(alignment: .topLeading) {
            if presentation.isCurrent, let photoAction {
                Menu {
                    Button(photoAction.title, systemImage: "trash", role: .destructive) {
                        guard presentation.isCurrent else { return }
                        photoDeletion.confirm([item], albumName: albumName)
                    }
                } label: {
                    Label(L10n.text("更多操作"), systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                        .frame(height: 34)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }
        }
        .tint(AlbumPaper.ink)
        .allowsHitTesting(presentation.isCurrent)
        .accessibilityHidden(!presentation.isCurrent)
        .albumPhotoDeletionAlert(photoDeletion) { photo in
            guard let deletePhoto else { throw CancellationError() }
            try await deletePhoto(.deletePhoto(photo.id))
        }
        .task(id: item.thumbnail) {
            if let data = await service.thumbnail(item, album: album) { preview = UIImage(data: data) }
            loading = false
        }
    }
}
