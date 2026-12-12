import SwiftUI

struct AlbumBatchSaveBar: ToolbarContent {
    let batch: AlbumBatchSave
    let items: [AlbumItem]
    let save: () -> Void

    var body: some ToolbarContent {
        if let state = batch.status {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) {
                    if state.item == nil || state.waiting || state.stopping {
                        ProgressView().controlSize(.small)
                    } else {
                        TransferProgressRing(fraction: state.overallProgress)
                            .frame(width: 22, height: 22)
                    }
                    Text(state.savedCountTitle)
                        .font(.headline).monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(phase(state))
                .accessibilityValue(state.savedCountTitle + "，" + state.overallProgress.formatted(.percent.precision(.fractionLength(0))))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("停止", action: batch.stop).disabled(state.stopping)
            }
        } else if batch.selecting {
            ToolbarItem(placement: .topBarTrailing) {
                Button("取消") { batch.setSelecting(false) }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button(!items.isEmpty && batch.selection.count == items.count ? "取消全选" : "全选") {
                    batch.toggleAll(items)
                }
                .disabled(items.isEmpty)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存到照片", systemImage: "square.and.arrow.down", action: save)
                    .labelStyle(.iconOnly)
                    .disabled(batch.selection.isEmpty)
            }
        }
    }

    private func phase(_ state: AlbumBatchSave.Status) -> String {
        if state.stopping { return "正在停止" }
        if state.waiting { return "等待下载" }
        if state.writing { return "正在存入照片" }
        return state.item == nil ? "正在准备" : "正在下载"
    }
}

extension AlbumBatchSave.Status {
    var savedCountTitle: String { "已保存 \(saved)/\(total)" }

    var overallProgress: Double {
        min(1, max(0, (Double(saved + failed) + fraction) / Double(max(1, total))))
    }
}
