import SwiftUI

struct AlbumDownloadSettings: Codable {
    var albumLimit: Int
    var memberLimit: Int
    let activeItems: Int
    let activeMembers: Int
}

extension TwelveAPI {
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
    let api: TwelveAPI
    @State private var settings: AlbumDownloadSettings?
    @State private var albumLimit = 4
    @State private var memberLimit = 2
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        AlbumForm {
            if let settings {
                Section {
                    Stepper(L10n.text("整本相册：%1$@ 项", String(describing: albumLimit)), value: $albumLimit, in: 1...128)
                        .onChange(of: albumLimit) { _, value in memberLimit = min(memberLimit, value) }
                    Stepper(L10n.text("每位成员：%1$@ 项", String(describing: memberLimit)), value: $memberLimit, in: 1...albumLimit)
                } header: { Text(L10n.text("原件下载上限")) } footer: { Text(L10n.text("实况照片按一项计算，浏览缩略图不占名额。达到上限后会自动等待。")) }
                Section(L10n.text("当前下载")) {
                    LabeledContent(L10n.text("进行中的项目"), value: String(settings.activeItems))
                    LabeledContent(L10n.text("下载中的成员"), value: String(settings.activeMembers))
                }
            } else if busy { ProgressView(L10n.text("读取下载设置")) }
            else {
                Button(L10n.text("重新读取")) { Task { await load(reset: true) } }
                    .albumGlassButton()
                    .listRowBackground(Color.clear)
            }
        }
        .disabled(busy)
        .refreshable { await load(reset: settings == nil) }
        .albumPageBackground()
        .albumMessageAlert($message, title: L10n.text("同时下载限制"))
        .navigationTitle(L10n.text("同时下载限制")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let settings {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("保存")) {
                        Task {
                            busy = true
                            defer { busy = false }
                            do { self.settings = try await api.saveDownloadSettings(album.id, total: albumLimit, perMember: memberLimit); message = L10n.text("设置已保存") }
                            catch { message = error.localizedDescription }
                        }
                    }
                    .accessibilityLabel(L10n.text("保存下载上限"))
                    .disabled(busy || albumLimit == settings.albumLimit && memberLimit == settings.memberLimit)
                }
            }
        }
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
