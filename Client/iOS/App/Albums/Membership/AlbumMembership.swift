import Foundation

enum AlbumJoinMode: String, Codable, CaseIterable, Identifiable {
    case approval, link, paused
    var id: Self { self }
    var title: String {
        switch self {
        case .approval: L10n.text("需我批准")
        case .link: L10n.text("持链接直接加入")
        case .paused: L10n.text("暂停新邀请")
        }
    }
}

enum AlbumJoinStatus: String, Decodable {
    case new, pending, denied, removed, joined
    var title: String {
        switch self {
        case .new: L10n.text("申请加入")
        case .pending: L10n.text("等待管理员批准")
        case .denied: L10n.text("申请未通过")
        case .removed: L10n.text("已移出相册")
        case .joined: L10n.text("已加入")
        }
    }
}

struct AlbumApplicationStatus: Decodable, Identifiable {
    let id: String
    let title: String
    let status: AlbumJoinStatus
}

struct AlbumInvitationPreview: Decodable {
    let title: String
    let mode: AlbumJoinMode
    let status: AlbumJoinStatus
    var legacy = false
    private enum CodingKeys: String, CodingKey { case title, mode, status }
}

struct AlbumInvitation: Identifiable {
    var id: URL { url }
    let url: URL
    let code: String
    let preview: AlbumInvitationPreview
}

struct AlbumMembership: Decodable {
    struct Person: Decodable, Identifiable {
        let id: String
        let name: String
        let assistant: Int?
        let access: String?
        let note: String?
        let created: Double
        var date: Date { Date(timeIntervalSince1970: created / 1000) }
    }
    let isOwner: Bool?
    let expires: Double?
    let offeredTo: String?
    let mode: AlbumJoinMode
    let requests: [Person]
    let members: [Person]
}

extension TwelveAPI {
    func preview(_ code: String) async throws -> AlbumInvitationPreview {
        let body = try JSONEncoder().encode(["invitation": code])
        do {
            return try await call(AlbumInvitationPreview.self, "invitation", method: "POST", body: body)
        } catch let error as AlbumHTTPError where error.status == 404 && error.code != "INVITATION_NOT_FOUND" {
            return AlbumInvitationPreview(title: L10n.text("好友分享的相册"), mode: .link, status: .new, legacy: true)
        }
    }

    func apply(_ invite: AlbumInvitation, name: String, note: String) async throws -> AlbumJoinStatus {
        let body = try JSONEncoder().encode(["invitation": invite.code, "name": name, "note": note])
        return try await call(AlbumInvitationPreview.self, "applications", method: "POST", body: body).status
    }

    func myApplications() async throws -> [AlbumApplicationStatus] {
        try await call([AlbumApplicationStatus].self, "applications")
    }

    func membership(_ album: Album.ID) async throws -> AlbumMembership {
        try await call(AlbumMembership.self, album.zone + "/members")
    }

    func updateMembership(_ album: Album.ID, _ action: [String: String]) async throws -> AlbumMembership {
        try await call(AlbumMembership.self, album.zone + "/members", method: "POST",
                       body: JSONEncoder().encode(action))
    }
}
