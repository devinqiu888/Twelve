import SwiftUI

struct MediaInfoView: View {
    let item: AlbumItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                LabeledContent("文件名", value: item.filename)
                LabeledContent("类型", value: item.kind.label)
                LabeledContent("添加时间") { Text(item.added.formatted(date: .abbreviated, time: .shortened)) }
                if let original = item.components?["original"] {
                    LabeledContent("原件大小", value: Int64(original.size).formatted(.byteCount(style: .file)))
                }
                if let paired = item.components?["paired"] {
                    Section("配对视频") {
                        LabeledContent("文件名", value: paired.filename)
                        LabeledContent("大小", value: Int64(paired.size).formatted(.byteCount(style: .file)))
                    }
                }
            }
            .navigationTitle("项目信息").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct MediaShareSheet: UIViewControllerRepresentable {
    let files: MediaFiles

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [files.original, files.paired].compactMap { $0 }, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
