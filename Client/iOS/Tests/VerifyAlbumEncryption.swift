import CryptoKit
import Foundation

@main enum VerifyAlbumEncryption {
    static func rejected(_ action: () throws -> Void) {
        do { try action(); fatalError("unexpectedly accepted") } catch {}
    }
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
        let key = SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) }
        let other = SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) }
        for n in [1,262144,AlbumCipher.block,AlbumCipher.block+1,2*AlbumCipher.block+19] {
            let data = Data(repeating:0x9a,count:n)
            try data.write(to:file("plain"))
            func seal(_ name: String) throws {
                try AlbumCipher.transform(file("plain"),to:file(name),key:key,context:"album/item/video",opening:false)
            }
            func open(_ k: Data = key, _ ctx: String = "album/item/video") throws {
                try AlbumCipher.transform(file("sealed"),to:file("opened"),key:k,context:ctx,opening:true)
            }
            try seal("sealed"); try seal("retry")
            let bytes = try Data(contentsOf:file("sealed")), retry = try Data(contentsOf:file("retry"))
            precondition(bytes == retry && bytes != data)
            try open()
            let opened = try Data(contentsOf:file("opened")); precondition(opened == data)
            rejected { try open(other) }; rejected { try open(key,"another/item/video") }
            var corrupt = bytes; corrupt[corrupt.count-1] ^= 1; try corrupt.write(to:file("sealed"))
            rejected { try open() }
            precondition(!FileManager.default.fileExists(atPath:file("opened").path))
            try bytes.dropLast().write(to:file("sealed")); rejected { try open() }
            if n > AlbumCipher.block {
                try bytes.prefix(AlbumCipher.block + AlbumCipher.overhead).write(to:file("sealed")); rejected { try open() }
            }
        }
        let member = Curve25519.KeyAgreement.PrivateKey(), outsider = Curve25519.KeyAgreement.PrivateKey()
        let info = Data("grant/test".utf8), id = AlbumCipher.fingerprint(key)
        let decoder = JSONDecoder()
        for malformed in [#"{"version":1}"#, #"{"version":2,"keyID":null}"#] {
            rejected { _ = try decoder.decode(AlbumProtectionState.self, from: Data(malformed.utf8)) }
        }
        let unprotected = try decoder.decode(AlbumProtectionState.self, from: Data(#"{"version":1,"keyID":null}"#.utf8))
        precondition(unprotected.keyID == nil)
        for parts: [String?] in [[id], [id,id,id], [nil], [id,nil]] {
            rejected { _ = try AlbumReadProtection.authorize(albumID: id, componentIDs: parts) { _ in throw AlbumKeyError.locked } }
        }
        rejected { _ = try AlbumReadProtection.authorize(albumID: id, componentIDs: [id,nil]) { _ in key } }
        rejected { _ = try AlbumReadProtection.authorize(albumID: nil, componentIDs: [id]) { _ in key } }
        let mediaKey = try AlbumReadProtection.authorize(albumID: id, componentIDs: [id,id,id]) { _ in key }
        precondition(mediaKey == key)
        let legacyKey = try AlbumReadProtection.authorize(albumID: id, componentIDs: [nil]) { _ in key }
        precondition(legacyKey == nil)
        let plainKey = try AlbumReadProtection.authorize(albumID: nil, componentIDs: [nil]) { _ in fatalError("unexpected key lookup") }
        precondition(plainKey == nil)
        let env = try AlbumCipher.wrap(key,publicKey:member.publicKey.rawRepresentation,info:info)
        let actual = try AlbumCipher.unwrap(env,privateKey:member,info:info,keyID:id)
        precondition(env.count == 80 && actual == key)
        rejected { _ = try AlbumCipher.unwrap(env,privateKey:outsider,info:info,keyID:id) }
        rejected { _ = try AlbumCipher.unwrap(env,privateKey:member,info:Data(),keyID:id) }
        rejected { _ = try AlbumCipher.unwrap(env,privateKey:member,info:info,keyID:AlbumCipher.fingerprint(other)) }
        print("PASS: media round trips, retry, damaged frames, missing/wrong device keys and HPKE scope")
    }
}
