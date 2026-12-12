import SwiftUI

struct AlbumInstanceView: View {
    let api: TwelveAPI
    let pair: AlbumInstancePair?
    var presentedAsSheet = false
    let updated: (AlbumInstance) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var instance: AlbumInstance?
    @State private var code = ""
    @State private var name = ""
    @State private var policy = "members"
    @State private var quota = ""
    @State private var busy = false
    @State private var message: String?
    @State private var albumAvailable: Bool?
    @State private var transferAvailable: Bool?

    var body: some View {
        AlbumForm {
            if let instance {
                if instance.isAdmin {
                    Section(L10n.text("服务设置")) {
                        TextField(L10n.text("服务名称"), text: $name)
                        Picker(L10n.text("谁可以新建相册"), selection: $policy) {
                            Text(L10n.text("所有成员")).tag("members")
                            Text(L10n.text("仅服务管理员")).tag("admin")
                        }
                        LabeledContent(L10n.text("新相册容量（MiB）")) {
                            TextField("MiB", text: $quota).multilineTextAlignment(.trailing).keyboardType(.numberPad)
                        }
                        Button(L10n.text("保存设置")) { save() }.albumGlassButton()
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      || !(1...1048576).contains(Int(quota) ?? 0))
                    }
                    if let usage = instance.usage {
                        Section(L10n.text("存储用量")) {
                            LabeledContent(L10n.text("已保存原件及缩略图"), value: bytes(usage.storedBytes))
                            LabeledContent(L10n.text("上传已预留"), value: bytes(usage.reservedBytes))
                            LabeledContent(L10n.text("实例总配额"), value: usage.limitBytes.map(bytes) ?? L10n.text("不限"))
                            LabeledContent(L10n.text("相册数量"), value: String(usage.albums))
                        }
                    }
                    Section(L10n.text("服务状态")) {
                        LabeledContent(L10n.text("相册接口"), value: status(albumAvailable))
                        LabeledContent(L10n.text("文件传输接口"), value: status(transferAvailable))
                        Button(L10n.text("重新检查")) { Task { await refresh() } }.albumGlassButton()
                    }
                    if !api.server.isHosted {
                        Section {
                            NavigationLink { AlbumConnectionCodeView(server: api.server, name: instance.name) } label: {
                                Label(L10n.text("分享服务连接码"), systemImage: "qrcode")
                            }
                        }
                    }
                } else if instance.claimable {
                    Section {
                        SecureField(L10n.text("终端显示的管理员配对码"), text: $code)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button(L10n.text("将此服务绑定到当前账号")) { claim() }.albumGlassButton().disabled(code.count != 32)
                    } header: { Text(L10n.text("认领此服务")) } footer: {
                        Text(L10n.text("请确认服务地址及当前登录账号。配对码仅在部署者终端生成，十分钟内有效。"))
                    }
                    LabeledContent(L10n.text("服务"), value: api.server.connectionLabel)
                } else { Text(L10n.text("此账号没有服务管理权限。")) }
            } else if busy { ProgressView(L10n.text("读取服务设置")) }
            else { Button(L10n.text("重新读取")) { Task { await refresh() } }.albumGlassButton() }
        }
        .disabled(busy)

        .albumPageBackground()
        .albumMessageAlert($message, title: L10n.text("管理此服务"))
        .navigationTitle(L10n.text("管理此服务")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if presentedAsSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("关闭")) { dismiss() }
                }
            }
        }
        .task { code = pair?.code ?? ""; await refresh() }
    }

    private func status(_ state: Bool?) -> String { state.map { $0 ? L10n.text("可用") : L10n.text("无法访问") } ?? L10n.text("检查中") }
    private func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .binary) }
    private func apply(_ value: AlbumInstance) {
        instance = value
        name = value.name
        policy = value.settings?.createPolicy ?? "members"
        quota = String(value.settings?.defaultAlbumMiB ?? 5120)
        albumAvailable = true
        updated(value)
    }
    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        do { apply(try await api.instance()) }
        catch { albumAvailable = false; message = error.localizedDescription }
        if instance?.isAdmin == true { transferAvailable = (try? await api.transferAvailable()) ?? false }
    }
    private func save() {
        guard let value = Int(quota), !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { apply(try await api.updateInstance(name: name, policy: policy, limit: value)); message = L10n.text("设置已保存") }
            catch { message = error.localizedDescription }
        }
    }
    private func claim() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                apply(try await api.claimInstance(code))
                code = ""
                message = L10n.text("当前账号已绑定为服务管理员")
                transferAvailable = (try? await api.transferAvailable()) ?? false
            } catch { message = error.localizedDescription }
        }
    }
}
