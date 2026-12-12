import SwiftUI

struct AlbumShareView: View {
    enum Action: Identifiable {
        case share, qrCode
        var id: Self { self }
    }

    let album: Album
    let service: AlbumService
    let action: Action
    @Environment(\.dismiss) private var dismiss
    @State private var link: URL?
    @State private var failure: String?
    @State private var attempt = 0
    @State private var copied = false

    var body: some View {
        Group {
            if action == .share, let link {
                SystemShareSheet(urls: [link])
            } else {
                NavigationStack {
                    Group {
                        if let link {
                            ScrollView {
                                VStack(spacing: 16) {
                                    Text(album.title).font(.title2.bold())
                                    AlbumQRCode(url: AlbumScanTarget.invitationQR(link, server: service.cloud.server))
                                    Text(L10n.text("用相机扫码打开相册邀请")).font(.subheadline)
                                    Text(link.absoluteString).font(.footnote).foregroundStyle(AlbumPaper.muted)
                                        .textSelection(.enabled)
                                    Button {
                                        UIPasteboard.general.url = link
                                        copied = true
                                    } label: {
                                        Label(copied ? L10n.text("已复制链接") : L10n.text("复制邀请链接"), systemImage: copied ? "checkmark" : "doc.on.doc")
                                    }.buttonStyle(.bordered).controlSize(.large)
                                }
                                .padding(24).frame(maxWidth: .infinity)
                            }
                        } else if let failure {
                            ContentUnavailableView {
                                Label(L10n.text("无法获取邀请"), systemImage: "link")
                            } description: {
                                Text(failure)
                            } actions: {
                                Button(L10n.text("重试")) { attempt += 1 }
                            }
                        } else {
                            ProgressView(L10n.text("正在获取相册邀请"))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .albumPageBackground()
                    .navigationTitle(action == .share ? L10n.text("分享邀请") : L10n.text("邀请二维码"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button(L10n.text("关闭")) { dismiss() } }
                        if let link {
                            ToolbarItem(placement: .primaryAction) {
                                ShareLink(item: link) { Label(L10n.text("分享邀请"), systemImage: "square.and.arrow.up") }
                            }
                        }
                    }
                }
            }
        }
        .task(id: attempt) {
            guard link == nil else { return }
            failure = nil
            do {
                let url = try await service.inviteURL(for: album.id)
                try Task.checkCancellation()
                link = url
            } catch {
                if !Task.isCancelled { failure = albumErrorMessage(error) }
            }
        }
    }
}
