import CryptoKit
import Foundation
import Security

enum AlbumKeyStore {
    private static func query(_ slot: String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "Twelve") + ".album-e2ee-v1",
         kSecAttrAccount as String:slot]
    }
    static func read(_ slot: String) throws -> Data? {
        var q = query(slot); q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary,&result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw NSError(domain:NSOSStatusErrorDomain,code:Int(status)) }
        return data
    }
    static func put(_ data: Data, _ slot: String) throws {
        var q = query(slot); q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary,nil)
        if status == errSecDuplicateItem {
            guard try read(slot) == data else { throw AlbumKeyError.mismatch }
        } else if status != errSecSuccess { throw NSError(domain:NSOSStatusErrorDomain,code:Int(status)) }
    }
}

extension TwelveAPI {
    typealias Protection = AlbumProtectionState
    func keySlot(_ zone: String) -> String { server.identityScope + "/" + zone }
    func pinnedKeyID(_ zone: String) throws -> String? {
        guard let bytes = try AlbumKeyStore.read(keySlot(zone)+"/pin") else { return nil }
        guard let id = String(data: bytes, encoding: .utf8) else { throw AlbumKeyError.invalid }
        return id
    }
    func verifyPolicy(_ zone: String, _ id: String?) throws {
        let slot = keySlot(zone)
        if let id {
            guard id.count == 64, id.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw AlbumKeyError.invalid }
            try AlbumKeyStore.put(Data(id.utf8), slot+"/pin")
        } else if try AlbumKeyStore.read(slot+"/pin") != nil { throw AlbumKeyError.mismatch }
    }
    func protection(_ zone: String) async throws -> String? {
        let state = try await call(Protection.self,zone+"/encryption")
        guard state.version == 1 else { throw AlbumKeyError.invalid }
        try verifyPolicy(zone,state.keyID)
        return state.keyID
    }
    func albumKey(_ zone: String, _ id: String) throws -> Data {
        try verifyPolicy(zone,id)
        guard let data = try AlbumKeyStore.read(keySlot(zone)+"/"+id), AlbumCipher.fingerprint(data) == id else { throw AlbumKeyError.locked }
        return data
    }
    func prepareKey(_ zone: String) throws -> String {
        let slot = keySlot(zone)
        if let pin = try AlbumKeyStore.read(slot+"/pin"), let id = String(data:pin,encoding:.utf8) {
            _ = try albumKey(zone,id)
            return id
        }
        let key = try AlbumKeyStore.read(slot+"/candidate") ?? SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) }
        try AlbumKeyStore.put(key,slot+"/candidate")
        let id = AlbumCipher.fingerprint(key)
        try AlbumKeyStore.put(key,slot+"/"+id)
        return id
    }
    func enableEncryption(_ zone: String) async throws {
        let id = try prepareKey(zone)
        let result = try await call(Protection.self,zone+"/encryption",method:"POST",body:JSONEncoder().encode(["keyID":id]))
        guard result.version == 1, result.keyID == id else { throw AlbumKeyError.mismatch }
        try verifyPolicy(zone,id)
    }
}
