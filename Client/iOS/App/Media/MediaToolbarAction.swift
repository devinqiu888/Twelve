import SwiftUI

struct MediaToolbarAction: View {
    let title: String
    let symbol: String
    var hint: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .medium)).frame(height: 24)
                Text(title).font(.caption.weight(.medium))
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hint ?? title)
    }
}
