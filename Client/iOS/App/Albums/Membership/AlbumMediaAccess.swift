enum AlbumMediaAccess: String, CaseIterable {
    case view, download, contribute

    init(serverValue: String?) {
        // Instances predating per-member permissions allowed contributions.
        self = serverValue.map { Self(rawValue: $0) ?? .view } ?? .contribute
    }

    var canDownload: Bool { self != .view }
    var canUpload: Bool { self == .contribute }

    var title: String {
        switch self {
        case .view: L10n.text("仅浏览预览")
        case .download: L10n.text("可保存原件")
        case .contribute: L10n.text("可上传和保存")
        }
    }
}
