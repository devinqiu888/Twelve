import Foundation

struct AlbumInstance: Decodable {
    struct Settings: Codable {
        var createPolicy: String
        var defaultAlbumMiB: Int
    }
    struct Usage: Decodable {
        let storedBytes: Int64
        let reservedBytes: Int64
        let limitBytes: Int64?
        let albums: Int
    }
    let name: String
    let isAdmin: Bool
    let claimable: Bool
    let canCreate: Bool
    let settings: Settings?
    let usage: Usage?
}

extension PartyPicAPI {
    func instance() async throws -> AlbumInstance {
        try await call(AlbumInstance.self, "instance")
    }
    func claimInstance(_ code: String) async throws -> AlbumInstance {
        try await call(AlbumInstance.self, "instance/claim", method: "POST",
                       body: JSONEncoder().encode(["code": code]))
    }
    func updateInstance(name: String, policy: String, limit: Int) async throws -> AlbumInstance {
        struct Edit: Encodable { let name: String; let createPolicy: String; let defaultAlbumMiB: Int }
        let update = Edit(name: name, createPolicy: policy, defaultAlbumMiB: limit)
        return try await call(AlbumInstance.self, "instance", method: "PATCH", body: JSONEncoder().encode(update))
    }
    func transferAvailable() async throws -> Bool {
        struct Directory: Decodable { let service: String; let version: Int }
        var request = URLRequest(url: transfers.appendingPathComponent("server-info"))
        request.timeoutInterval = 8
        let (data, response) = try await AlbumHTTP.session.data(for: request)
        try Self.check(response, data: data)
        let info = try JSONDecoder().decode(Directory.self, from: data)
        return info.service == "friend-album-transfer" && info.version == 1
    }
}
