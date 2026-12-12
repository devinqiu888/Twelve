import SwiftUI

struct AlbumInvitationView: View {
    let invitation: AlbumInvitation
    @ObservedObject var library: AlbumLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var note = ""
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(invitation.preview.title).font(.title2.bold())
                    Text(library.service.cloud.server.name).foregroundStyle(.secondary)
                }
                if invitation.preview.status != .new {
                    Text(invitation.preview.status.title)
                } else if invitation.preview.mode == .paused {
                    Text("管理员已暂停邀请。")
                } else {
                    if !invitation.preview.legacy {
                        Section {
                            TextField("你的称呼", text: $name)
                            if invitation.preview.mode == .approval {
                                TextField("给管理员留言（选填）", text: $note, axis: .vertical)
                            }
                        } footer: { Text("使用好友能认出的称呼。") }
                    }
                    Section {
                        Button(invitation.preview.mode == .link ? "加入相册" : "申请加入") {
                            busy = true
                            Task {
                                defer { busy = false }
                                do { try await library.apply(invitation, name: name, note: note) }
                                catch { if !AlbumForegroundSync.cancelled(error) { failure = albumErrorMessage(error) } }
                            }
                        }
                        .disabled(busy || (!invitation.preview.legacy && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                  || name.count > 40 || note.count > 200)
                        if busy { ProgressView() }
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle("相册邀请").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
        }
    }
}
