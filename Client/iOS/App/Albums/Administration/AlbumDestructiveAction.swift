import SwiftUI

enum AlbumDestructiveAction: Hashable, Identifiable {
    case deletePhoto(String)
    case dissolve
    case leave(String)

    var id: Self { self }

    static func forAlbum(_ album: Album?, capabilities: AlbumServer.Capabilities?) -> Self? {
        guard let album, let shared = album.serverMembership else { return nil }
        if !shared { return capabilities?.dissolveAlbum == true ? .dissolve : nil }
        guard capabilities?.leaveAlbum == true, let tag = album.membershipETag,
              tag.range(of: #"^"[\x{21}\x{23}-\x{7E}\x{80}-\x{FF}]*"\z"#,
                        options: .regularExpression) != nil else { return nil }
        return .leave(tag)
    }

    static func canDeletePhotos(in album: Album?, capabilities: AlbumServer.Capabilities?) -> Bool {
        capabilities?.deletePhoto == true && album?.serverMembership != nil && album?.canDeletePhotos == true
    }

    static func forPhoto(_ item: AlbumItem, album: Album?, capabilities: AlbumServer.Capabilities?) -> Self? {
        guard canDeletePhotos(in: album, capabilities: capabilities),
              item.kind != .video, UUID(uuidString: item.id) != nil else { return nil }
        return .deletePhoto(item.id)
    }

    var state: String {
        switch self {
        case .deletePhoto: "deleted"
        case .dissolve: "dissolved"
        case .leave: "left"
        }
    }

    var photoID: String? {
        if case let .deletePhoto(id) = self { return id }
        return nil
    }

    var condition: String? {
        if case let .leave(tag) = self { return tag }
        return nil
    }

    var path: String {
        switch self {
        case let .deletePhoto(id): "/photos/" + id
        case .dissolve: ""
        case .leave: "/members/me"
        }
    }

    var title: String {
        switch self {
        case .deletePhoto: L10n.text("从相册删除照片")
        case .dissolve: L10n.text("解散相册")
        case .leave: L10n.text("退出相册")
        }
    }

    func consequence(albumName: String) -> String {
        switch self {
        case .deletePhoto: L10n.text("删除后，「%1$@」中的所有成员都将无法再查看这张照片。", String(describing: albumName))
        case .dissolve: L10n.text("解散「%1$@」后，所有成员（包括你）都将失去访问权限，且无法恢复相册。", String(describing: albumName))
        case .leave: L10n.text("退出「%1$@」后，只有你会失去访问权限，其他成员仍可访问。", String(describing: albumName))
        }
    }

    static func retryable(_ error: Error) -> Bool {
        guard let status = (error as? AlbumHTTPError)?.status else { return true }
        return status >= 500 || [408, 429].contains(status)
    }
}

@MainActor
final class AlbumPhotoDeletion: ObservableObject {
    @Published fileprivate var prompt: Prompt?
    fileprivate var submitting = false
    @Published fileprivate var failure: Failure?

    fileprivate struct Failure {
        let message: String
        let retry: [AlbumItem]
    }

    fileprivate struct Prompt {
        let title: String
        let message: String
        let photos: [AlbumItem]
        let button: String
    }

    func confirm(_ photos: [AlbumItem], albumName: String) {
        guard !submitting, !photos.isEmpty else { return }
        failure = nil
        let target = photos.count == 1 ? "「\(photos[0].filename)」" : L10n.text("这 %1$@ 张照片", String(describing: photos.count))
        prompt = Prompt(title: photos.count == 1 ? L10n.text("从相册删除照片") : L10n.text("删除所选照片"),
                        message: L10n.text("删除后，「%1$@」中的所有成员都将无法再查看%2$@。", String(describing: albumName), String(describing: target)),
                        photos: photos,
                        button: photos.count == 1 ? L10n.text("删除照片") : L10n.text("删除 %1$@ 张照片", String(describing: photos.count)))
    }
}

extension View {
    func albumPhotoDeletionAlert(_ deletion: AlbumPhotoDeletion,
                                 submit: @escaping (AlbumItem) async throws -> Void) -> some View {
        modifier(AlbumPhotoDeletionAlert(deletion: deletion, submit: submit))
    }
}

private struct AlbumPhotoDeletionAlert: ViewModifier {
    @ObservedObject var deletion: AlbumPhotoDeletion
    let submit: (AlbumItem) async throws -> Void

    func body(content: Content) -> some View {
        content
            .alert(deletion.prompt?.title ?? "", isPresented: Binding(
                get: { deletion.prompt != nil },
                set: { if !$0 { deletion.prompt = nil } }
            ), presenting: deletion.prompt) { prompt in
                Button(L10n.text("取消"), role: .cancel) {}
                Button(prompt.button, role: .destructive) { start(prompt.photos) }
            } message: { prompt in
                Text(prompt.message)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let failure = deletion.failure {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.text("无法删除照片")).font(.headline)
                        Text(failure.message).font(.footnote)
                        HStack {
                            Button(L10n.text("关闭")) { deletion.failure = nil }
                            Spacer()
                            if !failure.retry.isEmpty {
                                Button(L10n.text("重试剩余 %1$@ 张照片", String(describing: failure.retry.count)), role: .destructive) {
                                    start(failure.retry)
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding()
                    .background(AlbumPaper.panel)
                }
            }
    }

    private func start(_ photos: [AlbumItem]) {
        guard !deletion.submitting else { return }
        deletion.submitting = true
        deletion.failure = nil
        Task { await delete(photos) }
    }

    private func delete(_ photos: [AlbumItem]) async {
        defer { deletion.submitting = false }
        var retry: [AlbumItem] = []
        var failure: String?
        var requiresConfirmation = false
        for photo in photos {
            do {
                try await submit(photo)
            } catch let error as AlbumHTTPError where error.code == "PHOTO_NOT_FOUND" {
                // The library already invalidated the missing photo.
            } catch {
                if AlbumDestructiveAction.retryable(error) {
                    retry.append(photo)
                } else {
                    requiresConfirmation = true
                }
                if failure == nil { failure = albumErrorMessage(error) }
            }
        }
        guard var message = failure else { return }
        if requiresConfirmation {
            message += L10n.text("\n如需再次删除，请重新确认。")
        }
        deletion.failure = .init(message: message, retry: retry)
    }
}
