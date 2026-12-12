import CloudKit
import Foundation

struct Album: Codable, Identifiable, Hashable {
    struct ID: Codable, Hashable {
        let zone: String
        let owner: String
        let shared: Bool
        var cloudStorage: Bool? = nil

        var zoneID: CKRecordZone.ID { .init(zoneName: zone, ownerName: owner) }
        var root: CKRecord.ID { .init(recordName: "album", zoneID: zoneID) }

        func identifies(_ other: Self) -> Bool {
            if cloudStorage == true && other.cloudStorage == true { return zone == other.zone }
            return self == other
        }
    }

    let id: ID
    let title: String
    let created: Date
    var pendingCount: Int? = nil
    var mediaVersion: String? = nil
    var access: String? = nil
    var assistant: Bool? = nil
    var handoffID: String? = nil
    var keyID: String? = nil
    var canManageMembers: Bool { id.cloudStorage == true && (!id.shared || assistant == true) }
    var mediaAccess: AlbumMediaAccess { AlbumMediaAccess(serverValue: access) }

}

enum MediaKind: String, Codable {
    case photo, livePhoto, video

    var label: String {
        switch self {
        case .photo: "照片"
        case .livePhoto: "实况照片"
        case .video: "视频"
        }
    }
}

struct AlbumItem: Codable, Identifiable, Equatable {
    let id: String
    let kind: MediaKind
    let filename: String
    let added: Date
    let thumbnail: Data?

    var components: [String: AlbumComponent]? = nil

    init(sample name: String, kind: MediaKind, preview: Data) {
        id = name
        self.kind = kind
        filename = name
        added = Date(timeIntervalSince1970: 1795996800)
        thumbnail = preview
    }

    init(id: String, kind: MediaKind, filename: String, added: Date, components: [String: AlbumComponent]) {
        self.id = id
        self.kind = kind
        self.filename = filename
        self.added = added
        self.thumbnail = nil
        self.components = components
    }

    init(_ record: CKRecord) throws {
        guard let kind = MediaKind(rawValue: record["kind"] as? String ?? ""),
              let name = record["filename"] as? String else { throw AlbumError.invalidMedia }
        id = record.recordID.recordName
        self.kind = kind
        filename = name
        added = record.creationDate ?? .distantPast
        thumbnail = record["thumbnail"] as? Data
    }
}

enum AlbumError: String, LocalizedError {
    case link = "无法打开这个相册。请确认链接来自 PartyPic，并请好友重新分享。"
    case invalidMedia = "无法读取完整原件。请确认照片及配对视频仍在系统照片或 iCloud 中。"
    case access = "请在系统设置中允许访问所选照片，再重新选择。"
    case saveAccess = "请在系统设置中允许 PartyPic 添加照片，然后重试保存。"
    case selectAgain = "无法访问这份原件。请在系统照片权限中将它加入允许访问的照片后重选。"
    case cloud = "请先在系统设置中登录 iCloud 并允许 PartyPic 使用 iCloud。"
    var errorDescription: String? { rawValue }
}

func albumErrorMessage(_ error: Error) -> String {
    guard let cloudError = error as? CKError else { return error.localizedDescription }
    switch cloudError.code {
    case .quotaExceeded: return "相册所有者的 iCloud 空间已满。腾出空间后可以重试。"
    case .networkFailure, .networkUnavailable: return "暂时无法连接 iCloud，请检查网络后重试。"
    case .notAuthenticated: return AlbumError.cloud.localizedDescription
    case .zoneNotFound, .userDeletedZone, .permissionFailure: return AlbumError.link.localizedDescription
    default: return error.localizedDescription
    }
}

struct AlbumService {
    let cloud: PartyPicAPI
    var localSample = false
    // Construct CloudKit only when opening an earlier iCloud album.
    var legacy: CloudKitAlbumService { CloudKitAlbumService() }

    func account() async throws -> String {
        if cloud.server.authentication != nil {
            return try AlbumAccountService(server: cloud.server).cacheAccount()
        }
        return try await AlbumDeviceIdentity.shared.identifier(for: cloud.server.identityScope)
    }
    func albums() async throws -> [Album] { try await cloud.albums() }
    func create(title: String, mode: AlbumJoinMode = .approval, encrypted: Bool = false) async throws -> Album { try await cloud.create(title, mode: mode, encrypted: encrypted) }

    func open(_ url: URL) async throws -> Album {
        if cloud.server.invitationCode(url) != nil { return try await cloud.join(url) }
        guard url.scheme == "https", let host = url.host?.lowercased(),
              host == "icloud.com" || host.hasSuffix(".icloud.com") else { throw AlbumServer.Problem.invitation }
        return try await legacy.open(legacy.metadata(for: url))
    }

    func inviteURL(for id: Album.ID) async throws -> URL {
        if id.cloudStorage == true { return try await cloud.invite(id) }
        return try await legacy.inviteURL(for: id)
    }

    func items(in id: Album.ID) async throws -> [AlbumItem] {
        if id.cloudStorage == true { return try await cloud.items(id) }
        return try await legacy.items(in: id)
    }

    func upload(_ files: MediaFiles, thumbnail: Data?, to id: Album.ID, itemID: String) async throws -> AlbumItem {
        if id.cloudStorage == true { return try await cloud.upload(files, thumbnail: thumbnail, album: id, id: itemID) }
        return try await legacy.upload(files, thumbnail: thumbnail, to: id, itemID: itemID)
    }

    func originals(for item: AlbumItem, in id: Album.ID,
                   waiting: (@Sendable (Bool) -> Void)? = nil,
                   progress: (@Sendable (Double) -> Void)? = nil) async throws -> MediaFiles {
        if localSample { return try PartyPicSample.original(item) }
        if id.cloudStorage == true { return try await cloud.originals(item, album: id, waiting: waiting, progress: progress) }
        return try await legacy.originals(for: item, in: id)
    }

    func thumbnail(_ item: AlbumItem, album: Album.ID) async -> Data? {
        if localSample { return item.thumbnail }
        if let bytes = item.thumbnail { return bytes }
        guard album.cloudStorage == true, item.components?["thumbnail"] != nil else { return nil }
        return try? await cloud.thumbnail(item, album: album, account: try await account())
    }
}
