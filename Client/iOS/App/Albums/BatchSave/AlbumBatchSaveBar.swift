import SwiftUI

struct AlbumBatchSaveBar: ToolbarContent {
    let batch: AlbumBatchSave
    let items: [AlbumItem]
    var uploads: AlbumUploads? = nil
    var canSave = true
    var delete: (() -> Void)? = nil
    var canDeleteSelection = false
    let save: () -> Void

    var body: some ToolbarContent {
        if batch.status != nil || uploads?.running == true {
            ToolbarItem(placement: .principal) {
                AlbumTransferIndicators(uploads: uploads, state: batch.status)
            }
        }
        if let state = batch.status {
            ToolbarItem(placement: .topBarTrailing) {
                if let uploads, uploads.running {
                    Menu {
                        Button(L10n.text("停止上传"), action: uploads.stop)
                        Button(L10n.text("停止下载"), action: batch.stop).disabled(state.stopping)
                    } label: { Label(L10n.text("传输操作"), systemImage: "ellipsis.circle") }
                } else {
                    Button(L10n.text("停止下载"), action: batch.stop).disabled(state.stopping)
                }
            }
        } else if batch.selecting {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L10n.text("取消")) { batch.setSelecting(false) }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button(!items.isEmpty && batch.selection.count == items.count ? L10n.text("取消全选") : L10n.text("全选")) {
                    batch.toggleAll(items)
                }
                .disabled(items.isEmpty)
            }
            if canSave {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("保存到照片"), systemImage: "square.and.arrow.down", action: save)
                        .labelStyle(.iconOnly)
                        .disabled(batch.selection.isEmpty)
                }
            }
            if let delete {
                ToolbarItem(placement: .bottomBar) {
                    Button(L10n.text("删除所选照片"), role: .destructive, action: delete)
                        .disabled(!canDeleteSelection)
                }
            }
        }
    }

}

struct AlbumTransferIndicators: View {
    let uploads: AlbumUploads?
    let state: AlbumBatchSave.Status?
    var onAlbumCard = false

    var body: some View {
        let small = onAlbumCard || (uploads?.running == true && state != nil)
        VStack(alignment: .leading, spacing: 1) {
            if let uploads, uploads.running {
                TransferCountTitle(direction: .upload, title: L10n.text("已上传 %1$@/%2$@", String(describing: uploads.completed), String(describing: uploads.total)),
                                   phase: uploads.fraction == nil ? L10n.text("正在准备上传") : L10n.text("正在上传"),
                                   fraction: uploads.fraction == nil ? nil : uploads.overall, compact: small, activityOnly: onAlbumCard)
            }
            if let state {
                TransferCountTitle(direction: .download, title: state.savedCountTitle, phase: state.phase,
                                   fraction: state.item == nil || state.waiting || state.stopping ? nil : state.overallProgress,
                                   compact: small, activityOnly: onAlbumCard)
            }
        }
    }
}

extension AlbumBatchSave.Status {
    var phase: String {
        if stopping { return L10n.text("正在停止下载") }
        if waiting { return L10n.text("等待下载") }
        if writing { return L10n.text("正在存入照片") }
        return item == nil ? L10n.text("正在准备下载") : L10n.text("正在下载")
    }

    var savedCountTitle: String { L10n.text("已保存 %1$@/%2$@", String(describing: saved), String(describing: total)) }

    var overallProgress: Double {
        min(1, max(0, (Double(saved + failed) + fraction) / Double(max(1, total))))
    }
}
