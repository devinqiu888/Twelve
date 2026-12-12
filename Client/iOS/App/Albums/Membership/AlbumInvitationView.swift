import SwiftUI

struct AlbumInvitationView: View {
    let invitation: AlbumInvitation
    @ObservedObject var library: AlbumLibrary
    @State private var presented = false
    @State private var name = ""
    @State private var note = ""
    @State private var busy = false
    @State private var failure: String?

    private var canJoin: Bool { invitation.preview.status == .new && invitation.preview.mode != .paused }
    private var requiresName: Bool { canJoin && !invitation.preview.legacy }
    private var title: String {
        if !canJoin { return L10n.text("相册邀请") }
        return invitation.preview.mode == .approval ? L10n.text("申请加入相册") : L10n.text("加入相册")
    }

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onAppear { presented = true }
            .alert(title, isPresented: $presented) {
                if requiresName {
                    TextField(L10n.text("你的称呼"), text: $name)
                    if invitation.preview.mode == .approval { TextField(L10n.text("给管理员留言（选填）"), text: $note) }
                }
                Button(canJoin ? L10n.text("取消") : L10n.text("关闭"), role: .cancel) { library.inviteClosed(invitation) }
                if canJoin {
                    Button(invitation.preview.mode == .approval ? L10n.text("申请加入") : L10n.text("加入")) {
                        guard !busy else { return }
                        busy = true
                        Task {
                            defer { busy = false }
                            do { try await library.apply(invitation, name: name, note: note) }
                            catch { if !AlbumForegroundSync.cancelled(error) { failure = albumErrorMessage(error) } }
                        }
                    }.disabled(busy || (requiresName && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                               || name.count > 40 || note.count > 200)
                }
            } message: {
                Text([invitation.preview.title, library.service.cloud.server.name,
                      canJoin ? "" : (invitation.preview.status == .new ? L10n.text("管理员已暂停邀请。") : invitation.preview.status.title)]
                    .filter { !$0.isEmpty }.joined(separator: "\n"))
            }
            .alert(L10n.text("无法加入相册"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button(L10n.text("取消"), role: .cancel) { library.inviteClosed(invitation) }
                Button(L10n.text("重新填写")) { presented = true }
            } message: { Text(failure ?? "") }
    }
}
