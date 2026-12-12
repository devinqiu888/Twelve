import SwiftUI

struct AlbumDownloadSettings: Codable {
    var albumLimit: Int
    var memberLimit: Int
    let activeItems: Int
    let activeMembers: Int
}

extension PartyPicAPI {
    fileprivate func downloadSettings(_ album: Album.ID) async throws -> AlbumDownloadSettings {
        try await call(AlbumDownloadSettings.self, album.zone + "/download-settings")
    }

    func saveDownloadSettings(_ album: Album.ID, total: Int, perMember: Int) async throws -> AlbumDownloadSettings {
        let body = try JSONEncoder().encode(["albumLimit": total, "memberLimit": perMember])
        return try await call(AlbumDownloadSettings.self, album.zone + "/download-settings", method: "PATCH", body: body)
    }
}

struct AlbumDownloadSettingsView: View {
    let album: Album
    let api: PartyPicAPI
    @State private var settings: AlbumDownloadSettings?
    @State private var albumLimit = 4
    @State private var memberLimit = 2
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Form {
            if let settings {
                Section {
                    Stepper("整本相册：\(albumLimit) 项", value: $albumLimit, in: 1...128)
                        .onChange(of: albumLimit) { _, value in memberLimit = min(memberLimit, value) }
                    Stepper("每位成员：\(memberLimit) 项", value: $memberLimit, in: 1...albumLimit)
                } header: { Text("原件下载上限") } footer: { Text("实况照片按一项计算，浏览缩略图不占名额。达到上限后会自动等待。") }
                Section("当前下载") {
                    LabeledContent("进行中的项目", value: String(settings.activeItems))
                    LabeledContent("下载中的成员", value: String(settings.activeMembers))
                    Button("刷新状态") { Task { await load(reset: false) } }
                }
                Button("保存下载上限") {
                    Task {
                        busy = true
                        defer { busy = false }
                        do { self.settings = try await api.saveDownloadSettings(album.id, total: albumLimit, perMember: memberLimit); message = "设置已保存" }
                        catch { message = error.localizedDescription }
                    }
                }.disabled(albumLimit == settings.albumLimit && memberLimit == settings.memberLimit)
            } else if busy { ProgressView("读取下载设置") }
            else { Button("重新读取") { Task { await load(reset: true) } } }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .disabled(busy)
        .navigationTitle("同时下载限制").navigationBarTitleDisplayMode(.inline)
        .task { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let value = try await api.downloadSettings(album.id)
            if reset || (albumLimit == settings?.albumLimit && memberLimit == settings?.memberLimit) {
                albumLimit = value.albumLimit
                memberLimit = value.memberLimit
            }
            settings = value
            message = nil
        } catch { message = error.localizedDescription }
    }
}
