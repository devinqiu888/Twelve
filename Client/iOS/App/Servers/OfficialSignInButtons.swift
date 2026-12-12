import SwiftUI

struct OfficialAdmissionButton: View {
    let requestAdmission: () -> Void

    var body: some View {
        Button(action: requestAdmission) {
            Text(L10n.text("连接拾贰官方服务"))
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
        }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(AlbumPaper.onAccent)
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .accessibilityHint(L10n.text("新设备需使用官方邀请码"))
        .accessibilityIdentifier("service.hosted")
    }
}
