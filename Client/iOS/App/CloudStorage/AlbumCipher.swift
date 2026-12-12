import CryptoKit
import Foundation

enum AlbumKeyError: String, LocalizedError {
    case locked = "这台设备还没有相册密钥。请在「端到端加密」中出示设备码。"
    case mismatch = "相册密钥或加密状态不符，已停止传输。"
    case invalid = "加密文件或授权码无效。"
    var errorDescription: String? { L10n.text(rawValue) }
}

struct AlbumProtectionState: Decodable {
    let version: Int
    let keyID: String?
    private enum CodingKeys: String, CodingKey { case version, keyID }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        version = try fields.decode(Int.self, forKey: .version)
        guard version == 1, fields.contains(.keyID) else { throw AlbumKeyError.invalid }
        keyID = try fields.decodeIfPresent(String.self, forKey: .keyID)
    }
}

enum AlbumReadProtection {
    static func authorize(albumID: String?, componentIDs: [String?], key: (String) throws -> Data) throws -> Data? {
        guard !componentIDs.isEmpty else { throw AlbumKeyError.invalid }
        let albumKey = try albumID.map(key)
        // Legacy plaintext is still subject to the device gate and the server's activation snapshot.
        if componentIDs.allSatisfy({ $0 == nil }) { return nil }
        guard let albumID, componentIDs.allSatisfy({ $0 == albumID }) else { throw AlbumKeyError.mismatch }
        return albumKey
    }
}

enum AlbumCipher {
    static let block = 1024 * 1024
    static let overhead = 48
    static func fingerprint(_ key: Data) -> String { SHA256.hash(data: key).map { String(format:"%02x",$0) }.joined() }

    // Each independently authenticated frame is reproducible for resumable PUTs.
    // A secret-derived content salt changes the one-use AES key if a retry changes even one byte.
    static func transform(_ source: URL, to dest: URL, key: Data, context: String, opening: Bool) throws {
        guard key.count == 32 else { throw AlbumKeyError.invalid }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let size = Int(try input.seekToEnd())
        try input.seek(toOffset: 0)
        let width = block + (opening ? overhead : 0)
        guard size > 0, size <= 2 * 1024 * 1024 * 1024 else { throw AlbumKeyError.invalid }
        let frames = (size + width - 1) / width
        let length = size - (opening ? frames * overhead : 0)
        guard length > (frames-1)*block else { throw AlbumKeyError.invalid }
        let root = SymmetricKey(data: key)
        func derive(_ label: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: root, info: Data("Twelve/v1/\(context)/\(length)/\(label)".utf8), outputByteCount: 32)
        }
        let mac = derive("content"), aes = derive("frame")
        let nonce = try AES.GCM.Nonce(data: Data(repeating:0,count:12))
        guard FileManager.default.createFile(atPath: dest.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: dest)
        var success = false
        defer { try? output.close(); if !success { try? FileManager.default.removeItem(at: dest) } }
        for index in 0..<frames {
            try Task.checkCancellation()
            let count = min(width, size-index*width)
            guard let data = try input.read(upToCount: count), data.count == count else { throw AlbumKeyError.invalid }
            let aad = Data("Twelve/v1/\(context)/\(length)/\(index)".utf8)
            let salt: Data
            if opening { salt = Data(data.prefix(32)) } else {
                var h = HMAC<SHA256>(key: mac)
                h.update(data: aad); h.update(data: data)
                salt = Data(h.finalize())
            }
            let frameKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: aes, salt: salt, info: aad, outputByteCount: 32)
            if opening {
                let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: data.dropFirst(32).dropLast(16), tag: data.suffix(16))
                try output.write(contentsOf: AES.GCM.open(box, using: frameKey, authenticating: aad))
            } else {
                let box = try AES.GCM.seal(data, using: frameKey, nonce: nonce, authenticating: aad)
                try output.write(contentsOf: salt + box.ciphertext + box.tag)
            }
        }
        try output.close()
        success = true
    }

    static func wrap(_ key: Data, publicKey: Data, info: Data) throws -> Data {
        let recipient = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
        var sender = try HPKE.Sender(recipientKey: recipient, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: info)
        return try sender.encapsulatedKey + sender.seal(key)
    }

    static func unwrap(_ envelope: Data, privateKey: Curve25519.KeyAgreement.PrivateKey, info: Data, keyID: String) throws -> Data {
        guard envelope.count == 80 else { throw AlbumKeyError.invalid }
        var recipient = try HPKE.Recipient(privateKey: privateKey, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: info,
                                           encapsulatedKey: Data(envelope.prefix(32)))
        let key = try recipient.open(Data(envelope.dropFirst(32)))
        guard fingerprint(key) == keyID else { throw AlbumKeyError.mismatch }
        return key
    }
}
