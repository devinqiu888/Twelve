import SwiftUI

struct AlbumInstanceView: View {
    let api: PartyPicAPI
    let pair: AlbumInstancePair?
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
        NavigationStack {
            Form {
                if let message { Text(message).foregroundStyle(.secondary) }
                if let instance {
                    if instance.isAdmin {
                        Section("服务设置") {
                            TextField("服务名称", text: $name)
                            Picker("谁可以新建相册", selection: $policy) {
                                Text("所有成员").tag("members")
                                Text("仅服务管理员").tag("admin")
                            }
                            LabeledContent("新相册容量（MiB）") {
                                TextField("MiB", text: $quota).multilineTextAlignment(.trailing).keyboardType(.numberPad)
                            }
                            Button("保存设置") { save() }
                                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                          || !(1...1048576).contains(Int(quota) ?? 0))
                        }
                        if let usage = instance.usage {
                            Section("存储用量") {
                                LabeledContent("已保存原件及缩略图", value: bytes(usage.storedBytes))
                                LabeledContent("上传已预留", value: bytes(usage.reservedBytes))
                                LabeledContent("实例总配额", value: usage.limitBytes.map(bytes) ?? "不限")
                                LabeledContent("相册数量", value: String(usage.albums))
                            }
                        }
                        Section("服务状态") {
                            LabeledContent("相册接口", value: status(albumAvailable))
                            LabeledContent("文件传输接口", value: status(transferAvailable))
                            Button("重新检查") { Task { await refresh() } }
                        }
                        if !api.server.isHosted {
                            Section {
                                NavigationLink("分享服务连接码") { AlbumConnectionCodeView(server: api.server, name: instance.name) }
                            }
                        }
                    } else if instance.claimable {
                        Section {
                            SecureField("终端显示的管理员配对码", text: $code)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            Button("将此服务绑定到当前账号") { claim() }.disabled(code.count != 32)
                        } header: { Text("认领此服务") } footer: {
                            Text("请确认服务地址及当前登录账号。配对码仅在部署者终端生成，十分钟内有效。")
                        }
                        LabeledContent("服务", value: api.server.connectionLabel)
                    } else { Text("此账号没有服务管理权限。") }
                } else if busy { ProgressView("读取服务设置") }
                else { Button("重新读取") { Task { await refresh() } } }
            }
            .disabled(busy)
            .navigationTitle("管理此服务").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .task { code = pair?.code ?? ""; await refresh() }
        }
    }

    private func status(_ state: Bool?) -> String { state.map { $0 ? "可用" : "无法访问" } ?? "检查中" }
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
            do { apply(try await api.updateInstance(name: name, policy: policy, limit: value)); message = "设置已保存" }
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
                message = "当前账号已绑定为服务管理员"
                transferAvailable = (try? await api.transferAvailable()) ?? false
            } catch { message = error.localizedDescription }
        }
    }
}
