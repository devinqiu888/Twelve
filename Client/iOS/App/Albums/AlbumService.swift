import Foundation

struct Album: Codable, Identifiable, Hashable {
    struct ID: Codable, Hashable {
        let zone: String
        let owner: String
        let shared: Bool
        var cloudStorage: Bool? = nil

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
    var revision: Int? = nil
    var canDeletePhotos: Bool? = nil
    var membershipETag: String? = nil
    var canManageMembers: Bool { id.cloudStorage == true && (!id.shared || assistant == true) }
    var mediaAccess: AlbumMediaAccess { AlbumMediaAccess(serverValue: access) }
    var serverMembership: Bool? { id.cloudStorage == true ? id.shared : nil }

}

enum MediaKind: String, Codable {
    case photo, livePhoto, video

    var label: String {
        switch self {
        case .photo: L10n.text("照片")
        case .livePhoto: L10n.text("实况照片")
        case .video: L10n.text("视频")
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

}

enum AlbumError: String, LocalizedError {
    case link = "无法打开这个相册。请确认链接来自 拾贰，并请好友重新分享。"
    case invalidMedia = "无法读取完整原件。请确认照片及配对视频仍在系统照片中。"
    case access = "请在系统设置中允许访问所选照片，再重新选择。"
    case saveAccess = "请在系统设置中允许 拾贰 添加照片，然后重试保存。"
    case selectAgain = "无法访问这份原件。请在系统照片权限中将它加入允许访问的照片后重选。"
    var errorDescription: String? { L10n.text(rawValue) }
}

func albumErrorMessage(_ error: Error) -> String {
    error.localizedDescription
}

struct AlbumService {
    let cloud: TwelveAPI
    var localSample = false

    func account() async throws -> String {
        if cloud.server.authentication != nil {
            return try AlbumAccountService(server: cloud.server).cacheAccount()
        }
        return try await AlbumDeviceIdentity.shared.identifier(for: cloud.server.identityScope)
    }
    func albums() async throws -> [Album] { try await cloud.albums() }
    func create(title: String, mode: AlbumJoinMode = .approval, encrypted: Bool = false) async throws -> Album { try await cloud.create(title, mode: mode, encrypted: encrypted) }

    func open(_ url: URL) async throws -> Album {
        guard cloud.server.invitationCode(url) != nil else { throw AlbumServer.Problem.invitation }
        return try await cloud.join(url)
    }

    func inviteURL(for id: Album.ID) async throws -> URL {
        guard id.cloudStorage == true else { throw AlbumError.link }
        return try await cloud.invite(id)
    }

    func items(in id: Album.ID) async throws -> [AlbumItem] {
        guard id.cloudStorage == true else { throw AlbumError.link }
        return try await cloud.items(id)
    }

    func upload(_ files: MediaFiles, thumbnail: Data?, to id: Album.ID, itemID: String, progress: @escaping @Sendable (Double) -> Void) async throws -> AlbumItem {
        guard id.cloudStorage == true else { throw AlbumError.link }
        return try await cloud.upload(files, thumbnail: thumbnail, album: id, id: itemID, progress: progress)
    }

    func originals(for item: AlbumItem, in id: Album.ID,
                   waiting: (@Sendable (Bool) -> Void)? = nil,
                   progress: (@Sendable (Double) -> Void)? = nil) async throws -> MediaFiles {
        if localSample { return try TwelveSample.original(item) }
        guard id.cloudStorage == true else { throw AlbumError.link }
        return try await cloud.originals(item, album: id, waiting: waiting, progress: progress)
    }

    func thumbnail(_ item: AlbumItem, album: Album.ID) async -> Data? {
        if localSample { return item.thumbnail }
        guard album.cloudStorage == true, item.components?["thumbnail"] != nil else { return nil }
        return try? await cloud.thumbnail(item, album: album, account: try await account())
    }
}
