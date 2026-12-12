import SwiftUI

struct AlbumStartView: View {
    @ObservedObject var connections: AlbumConnections

    var body: some View {
        Group {
            if let server = connections.deviceGate {
                DeviceAdmissionView(server: server, connections: connections).id(server.id)
            } else if let server = connections.passwordServer {
                NASPasswordView(server: server, connections: connections).id(server.id)
            } else if let server = connections.loginServer {
                AlbumAccountLoginView(server: server, connections: connections).id(server.id)
            } else if let library = connections.library {
                AlbumHomeView(library: library, connections: connections).id(ObjectIdentifier(library))
            } else {
                AlbumServiceChoice(connections: connections)
            }
        }
        .tint(AlbumPaper.accent)
        .alert("无法打开邀请", isPresented: Binding(get: { connections.linkError != nil }, set: { if !$0 { connections.linkError = nil } })) {
            Button("好") { connections.linkError = nil }
        } message: { Text(connections.linkError ?? "") }
        .onReceive(NotificationCenter.default.publisher(for: .albumLoginRequired)) { note in
            if let id = note.object as? String { connections.loginExpired(for: id) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .deviceAdmissionRequired)) { note in
            if let id = note.object as? String { connections.requireDeviceCode(for: id) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .nasConnectionRequired)) { note in
            if let id = note.object as? String { connections.passwordExpired(for: id) }
        }
        .sheet(isPresented: $connections.settingsPresented, onDismiss: {
            connections.settingsClosed()
        }) {
            AlbumServerSettingsView(connections: connections)
        }
    }
}

private struct AlbumServiceChoice: View {
    @ObservedObject var connections: AlbumConnections
    @State private var connecting = false
    @State private var error: String?

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 24)
                    AlbumPrints()
                    Spacer(minLength: 24)
                    Text("选择相册服务").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(connections.pendingInvite == nil ? "你的原图、实况照片和视频都将保存在所选服务中。" : "连接好友使用的相册服务后，即可加入邀请中的相册。")
                        .font(.body).foregroundStyle(.secondary).padding(.top, 8)
                    if let error {
                        Text(error).font(.callout).foregroundStyle(.red).padding(.top, 12)
                    }
                    VStack(spacing: 12) {
                        SampleAlbumButton()
                        Button {
                            connecting = true
                        } label: {
                            choice(connecting ? "正在连接…" : "加入 PartyPic 官方服务", "当前为邀请制，已有设备可直接使用", "ticket", primary: true)
                        }
                        .accessibilityLabel(connecting ? "正在连接…" : "加入 PartyPic 官方服务")
                        .accessibilityHint("新设备需使用官方邀请码")
                        .accessibilityIdentifier("service.hosted")
                        .disabled(connecting)
                        Button {
                            connecting = false
                            error = nil
                            connections.beginSetup(.scan)
                        } label: {
                            choice("扫码连接", "扫描管理员提供的相册二维码", "qrcode.viewfinder", primary: false)
                        }
                        .accessibilityIdentifier("service.scan")
                        Button {
                            connecting = false
                            error = nil
                            connections.settingsPresented = true
                        } label: {
                            choice("连接自己的服务", "填写你的相册服务地址", "server.rack", primary: false)
                        }
                        .accessibilityLabel("连接自己的服务")
                        .accessibilityHint("填写你的相册服务地址")
                        .accessibilityIdentifier("service.custom")
                    }
                    .buttonStyle(.plain).padding(.top, 26)
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 24).frame(maxWidth: 520)
                .frame(minHeight: proxy.size.height).frame(maxWidth: .infinity)
            }
        }
        .background(AlbumPaper.background.ignoresSafeArea())
        .task(id: connecting) {
            guard connecting else { return }
            error = nil
            do {
                let server = try await AlbumServer.discover(AlbumServer.hosted.api.absoluteString)
                try Task.checkCancellation()
                guard !connections.settingsPresented else { return }
                connections.select(server)
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "暂时无法连接 PartyPic 服务。你可以重试，或连接自己的服务。"
            }
            connecting = false
        }
    }

    private func choice(_ title: String, _ detail: String, _ icon: String, primary: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).opacity(0.85)
            }
            Spacer(minLength: 4)
            if primary && connecting { ProgressView().tint(.white) }
            else { Image(systemName: "arrow.right").font(.body.weight(.medium)) }
        }
        .multilineTextAlignment(.leading)
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(primary ? Color.white : .primary)
        .background(primary ? Color(red: 0.16, green: 0.30, blue: 0.23) : Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16))

    }
}
