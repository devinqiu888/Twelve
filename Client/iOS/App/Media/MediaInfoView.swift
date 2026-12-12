import SwiftUI

struct MediaInfoView: View {
    let item: AlbumItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AlbumList {
                LabeledContent(L10n.text("文件名"), value: item.filename)
                LabeledContent(L10n.text("类型"), value: item.kind.label)
                LabeledContent(L10n.text("添加时间")) { Text(item.added.formatted(date: .abbreviated, time: .shortened)) }
                if let original = item.components?["original"] {
                    LabeledContent(L10n.text("原件大小"), value: Int64(original.size).formatted(.byteCount(style: .file)))
                }
                if let paired = item.components?["paired"] {
                    Section(L10n.text("配对视频")) {
                        LabeledContent(L10n.text("文件名"), value: paired.filename)
                        LabeledContent(L10n.text("大小"), value: Int64(paired.size).formatted(.byteCount(style: .file)))
                    }
                }
            }
            .albumPageBackground()
            .navigationTitle(L10n.text("项目信息")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.text("完成")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct SystemShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in dismiss() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct MediaShareSheet: View {
    let files: MediaFiles

    var body: some View {
        SystemShareSheet(urls: [files.original, files.paired].compactMap { $0 })
    }
}
