import CryptoKit
import SwiftUI

private struct DeviceCode {
    let publicKey: Data
    let challenge: Data
    let url: URL
    init?(url: URL, album: String, id: String) {
        guard let parts = URLComponents(url:url,resolvingAgainstBaseURL:false), parts.scheme == "twelve-key",
              parts.host == "request", parts.path == "/\(album)/\(id)", parts.queryItems?.count == 1,
              parts.queryItems?.first?.name == "pk", let raw = parts.queryItems?.first?.value,
              let key = Data(base64Encoded:raw), key.count == 32, let fragment = parts.fragment,
              let challenge = Data(base64Encoded:fragment), challenge.count == 32 else { return nil }
        self.publicKey = key; self.challenge = challenge; self.url = url
    }
    static func make(_ key: Data, _ album: String, _ id: String, challenge: Data) throws -> URL {
        var u = URLComponents()
        u.scheme = "twelve-key"; u.host = "request"; u.path = "/\(album)/\(id)"
        u.queryItems = [.init(name:"pk",value:key.base64EncodedString())]
        u.fragment = challenge.base64EncodedString()
        guard let url = u.url else { throw AlbumKeyError.invalid }
        return url
    }
}

struct AlbumEncryptionView: View {
    let album: Album
    let api: TwelveAPI
    let changed: () async -> Void
    @State private var loaded = false
    @State private var keyID: String?
    @State private var unlocked = false
    @State private var busy = false
    @State private var confirming = false
    @State private var scanning = false
    @State private var approval: DeviceCode?
    @State private var request: URL?
    @State private var message: String?
    @State private var requestID: UUID?

    var body: some View {
        AlbumForm {
            if !loaded {
                Button(L10n.text("读取加密状态")) { Task { await load() } }.albumGlassButton()
            } else if let keyID {
                Label(L10n.text("端到端加密已开启"),systemImage:"lock.fill")
                Text(L10n.text("只保护开启后添加的媒体；此前的照片不会迁移。官方无法恢复密钥。"))
                if unlocked {
                    Text(L10n.text("本设备已获授权。"))
                    if !album.id.shared {
                        Button(L10n.text("扫码授权新设备")) { scanning = true }.albumGlassButton()
                    }
                } else {
                    Text(L10n.text("请向相册所有者当面出示设备码。扫码并确认后，此设备会自动解锁。"))
                    if let request { AlbumQRCode(url:request) }
                    Button(request == nil ? L10n.text("显示设备码") : L10n.text("重新生成设备码")) { requestID = UUID() }.albumGlassButton()
                }
                if let approval {
                    Text(L10n.text("请确认正在授权的是眼前的设备。获授权者可解密其有权获取的照片。"))
                    Button(L10n.text("确认授权这台设备")) { Task { await approve(approval,keyID) } }.albumGlassButton().disabled(busy)
                    Button(L10n.text("取消授权"), role:.cancel) { self.approval = nil }.albumGlassButton()
                }
            } else {
                Text(L10n.text("当前相册未启用端到端加密。开启后不能关闭；失去所有持钥设备后无法找回加密照片。"))
                if !album.id.shared { Button(L10n.text("为今后的上传开启加密")) { confirming = true }.albumGlassButton().disabled(busy) }
            }
        }

        .albumPageBackground()
        .albumMessageAlert($message, title: L10n.text("端到端加密"))
        .navigationTitle(L10n.text("端到端加密"))
        .confirmationDialog(L10n.text("开启后不可关闭，旧照片不会加密。"),isPresented:$confirming,titleVisibility:.visible) {
            Button(L10n.text("确认开启")) { Task { await enable() } }
        }
        .sheet(isPresented:$scanning) {
            AlbumConnectionScanner(acceptsDevice:{ DeviceCode(url:$0,album:album.id.zone,id:keyID ?? "") != nil }) { url in
                approval = DeviceCode(url:url,album:album.id.zone,id:keyID ?? "")
                scanning = false
            }
        }
        .task { await load() }
        .task(id:requestID) { if requestID != nil, let keyID { await waitForOwner(keyID) } }
    }
    private func info(_ id: String) -> Data { Data("Twelve/grant/v1/\(api.server.identityScope)/\(album.id.zone)/\(id)".utf8) }
    private func load() async {
        do {
            keyID = try await api.protection(album.id.zone)
            unlocked = keyID.flatMap { try? api.albumKey(album.id.zone,$0) } != nil
            loaded = true
        } catch { message = error.localizedDescription }
    }
    private func enable() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do { try await api.enableEncryption(album.id.zone); await changed(); await load() }
        catch { message = error.localizedDescription }
    }
    private func approve(_ code: DeviceCode,_ id: String) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do {
            let envelope = try AlbumCipher.wrap(api.albumKey(album.id.zone,id),publicKey:code.publicKey,info:info(id) + code.challenge)
            _ = try await api.call(TwelveAPI.Empty.self,album.id.zone+"/key-approval",method:"POST",
                                   body:JSONEncoder().encode(["publicKey":code.publicKey,"envelope":envelope]))
            approval = nil; message = L10n.text("设备已授权。")
        } catch { message = error.localizedDescription }
    }
    private struct Response: Decodable { let envelope: Data? }
    private func waitForOwner(_ id: String) async {
        let secret = Curve25519.KeyAgreement.PrivateKey()
        let pub = secret.publicKey.rawRepresentation
        let challenge = SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) }
        request = nil; message = nil
        do {
            _ = try await api.call(TwelveAPI.Empty.self,album.id.zone+"/key-request",method:"POST",body:JSONEncoder().encode(["publicKey":pub]))
            try Task.checkCancellation()
            request = try DeviceCode.make(pub,album.id.zone,id,challenge:challenge)
            let deadline = ContinuousClock.now + .seconds(300)
            while ContinuousClock.now < deadline {
                try await Task.sleep(for:.seconds(2))
                let reply = try await api.call(Response.self,album.id.zone+"/key-request")
                try Task.checkCancellation()
                if let env = reply.envelope {
                    let key = try AlbumCipher.unwrap(env,privateKey:secret,info:info(id) + challenge,keyID:id)
                    try AlbumKeyStore.put(key,api.keySlot(album.id.zone)+"/"+id)
                    request = nil; unlocked = true; await changed(); return
                }
            }
            request = nil; message = L10n.text("设备码已过期，请重新生成。")
        } catch { if !Task.isCancelled { request = nil; message = error.localizedDescription } }
    }
}
