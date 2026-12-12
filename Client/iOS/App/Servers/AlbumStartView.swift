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
        .disabled(connections.isDiscovering)
        .overlay {
            if connections.isDiscovering {
                VStack(spacing: 12) {
                    ProgressView(L10n.text("正在连接相册服务"))
                    Button(L10n.text("取消")) { connections.clearPendingInvite() }
                }
                .padding(24)
                .background(AlbumPaper.panel, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .tint(AlbumPaper.accent)
        .alert(L10n.text("无法打开服务或邀请"), isPresented: Binding(get: { connections.linkError != nil }, set: { if !$0 { connections.linkError = nil } })) {
            Button(L10n.text("好")) { connections.linkError = nil }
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
    @State private var scanning = false

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 28)
                    VStack(spacing: 16) {
                        Image("WelcomeCat")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 112, height: 112)
                            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                            .padding(.bottom, 8)
                            .accessibilityHidden(true)
                        Text(connections.pendingInvite == nil ? L10n.text("欢迎使用拾贰") : L10n.text("加入好友的相册"))
                            .font(.largeTitle.bold())
                            .foregroundStyle(AlbumPaper.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(connections.pendingInvite == nil
                             ? L10n.text("和朋友一起，把原图、实况照片和视频收藏在同一本相册里。")
                             : L10n.text("连接好友使用的相册服务，即可打开邀请。"))
                            .font(.body)
                            .foregroundStyle(AlbumPaper.muted)
                            .frame(maxWidth: 320)
                        SampleAlbumButton()
                            .buttonStyle(.borderless)
                    }
                    .multilineTextAlignment(.center)
                    Spacer(minLength: 44)
                    VStack(spacing: 8) {
                        OfficialAdmissionButton(requestAdmission: connections.beginOfficialAdmission)
                        Button { scanning = true } label: {
                            Label(L10n.text("扫一扫"), systemImage: "qrcode.viewfinder")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .accessibilityIdentifier("service.scan")
                        Button(L10n.text("手动连接服务")) { connections.beginSetup(.manual) }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("service.alternatives")
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
                .frame(maxWidth: 480)
                .frame(minHeight: viewport.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color("album_welcome").ignoresSafeArea())
        .albumScanner(isPresented: $scanning, connections: connections)
    }
}
