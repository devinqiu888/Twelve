import SwiftUI

struct AlbumCreationSettings {
    var mode: AlbumJoinMode = .approval
    var days = 0
    var customDownloads = false
    var albumLimit = 4
    var memberLimit = 2

    // Enable direct joining only after the requested expiry is confirmed.
    var initialMode: AlbumJoinMode { days > 0 ? .approval : mode }

    func apply(to album: Album.ID, api: TwelveAPI) async -> [String] {
        var warnings: [String] = []
        if days > 0 {
            do {
                let membership = try await api.updateMembership(album, ["action": "expiry", "days": String(days)])
                if (membership.expires ?? 0) <= 0 {
                    warnings.append(L10n.text("未能确认邀请有效期，请在分享链接前核对。"))
                } else if mode != initialMode {
                    let updated = try await api.updateMembership(album, ["action": "mode", "mode": mode.rawValue])
                    if updated.mode != mode { warnings.append(L10n.text("未能确认加入方式。")) }
                }
            } catch {
                warnings.append(L10n.text("未能确认邀请有效期或加入方式，请在分享链接前核对。"))
            }
        }
        if customDownloads {
            do {
                let result = try await api.saveDownloadSettings(album, total: albumLimit, perMember: memberLimit)
                if result.albumLimit != albumLimit || result.memberLimit != memberLimit {
                    warnings.append(L10n.text("服务返回的原件同时下载上限与所选值不同。"))
                }
            } catch {
                warnings.append(L10n.text("未能确认原件同时下载上限。"))
            }
        }
        return warnings
    }
}

struct AlbumCreationSettingsFields: View {
    @Binding var settings: AlbumCreationSettings

    var body: some View {
        Section(L10n.text("邀请设置")) {
            Picker(L10n.text("加入方式"), selection: $settings.mode) {
                Text(AlbumJoinMode.approval.title).tag(AlbumJoinMode.approval)
                Text(AlbumJoinMode.link.title).tag(AlbumJoinMode.link)
            }
            Picker(L10n.text("邀请链接有效期"), selection: $settings.days) {
                Text(L10n.text("长期有效")).tag(0)
                ForEach([1, 7, 30], id: \.self) { days in Text(L10n.text("%1$@ 天", String(describing: days))).tag(days) }
            }
        }
        Section {
            Toggle(L10n.text("自定义下载上限"), isOn: $settings.customDownloads)
            if settings.customDownloads {
                Stepper(L10n.text("整本相册：%1$@ 项", String(describing: settings.albumLimit)), value: $settings.albumLimit, in: 1...128)
                    .onChange(of: settings.albumLimit) { _, total in
                        settings.memberLimit = min(total, settings.memberLimit)
                    }
                Stepper(L10n.text("每位成员：%1$@ 项", String(describing: settings.memberLimit)), value: $settings.memberLimit, in: 1...settings.albumLimit)
            }
        } header: { Text(L10n.text("同时下载原件")) } footer: {
            Text(L10n.text("默认使用服务设置。达到上限时，后续下载会排队，不影响浏览缩略图。"))
        }
    }
}
