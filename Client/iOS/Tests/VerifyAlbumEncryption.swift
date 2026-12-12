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
        let env = try AlbumCipher.wrap(key,publicKey:member.publicKey.rawRepresentation,info:info)
        let actual = try AlbumCipher.unwrap(env,privateKey:member,info:info,keyID:id)
        precondition(env.count == 80 && actual == key)
        rejected { _ = try AlbumCipher.unwrap(env,privateKey:outsider,info:info,keyID:id) }
        rejected { _ = try AlbumCipher.unwrap(env,privateKey:member,info:Data(),keyID:id) }
        rejected { _ = try AlbumCipher.unwrap(env,privateKey:member,info:info,keyID:AlbumCipher.fingerprint(other)) }
        print("PASS: media round trips, retry, damaged frames, missing/wrong device keys and HPKE scope")
    }
}
