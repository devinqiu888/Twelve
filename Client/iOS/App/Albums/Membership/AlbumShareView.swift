import SwiftUI

struct AlbumShareView: View {
    let album: Album
    let service: AlbumService
    @Environment(\.dismiss) private var dismiss
    @State private var link: URL?
    @State private var failure: String?
    @State private var attempt = 0
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text(album.title).font(.title2.bold())
                    if let link {
                        AlbumQRCode(url: AlbumScanTarget.invitationQR(link, server: service.cloud.server))
                        Text("用相机扫码打开相册邀请").font(.subheadline)
                        Text(link.absoluteString).font(.footnote).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.url = link
                            copied = true
                        } label: {
                            Label(copied ? "已复制链接" : "复制邀请链接", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }.buttonStyle(.bordered).controlSize(.large)
                        Divider()
                        ShareLink(item: link) { Label("系统分享", systemImage: "square.and.arrow.up") }
                            .frame(minHeight: 44)
                    } else if let failure {
                        Text(failure).foregroundStyle(.secondary)
                        Button("重新获取邀请") { attempt += 1 }
                    } else { ProgressView("正在获取相册邀请") }
                }
                .padding(24).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            .navigationTitle("分享相册").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .task(id: attempt) {
            failure = nil
            do {
                let url = try await service.inviteURL(for: album.id)
                try Task.checkCancellation()
                link = url
            } catch { if !Task.isCancelled { failure = albumErrorMessage(error) } }
        }
    }
}
