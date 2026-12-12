import SwiftUI
import UIKit

@main
final class TwelveApp: UIResponder, UIApplicationDelegate {}

// This UIKit scene owns the hosting controller and its foreground transitions.
@MainActor
final class AlbumSceneLifecycle: ObservableObject {
    @Published var phase: ScenePhase = .inactive
}

@MainActor
final class AlbumSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let connections = AlbumConnections()
    private let lifecycle = AlbumSceneLifecycle()

    private var iconRefresh: Task<Void, Never>?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.tintColor = UIColor(AlbumPaper.accent)
        window.backgroundColor = UIColor(AlbumPaper.background)
        window.rootViewController = UIHostingController(rootView: AlbumStartView(connections: connections).environmentObject(lifecycle))
        self.window = window
        window.makeKeyAndVisible()
        if let activity = options.userActivities.first(where: { $0.activityType == NSUserActivityTypeBrowsingWeb }) {
            self.scene(scene, continue: activity)
        } else { self.scene(scene, openURLContexts: options.urlContexts) }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        iconRefresh?.cancel()
        iconRefresh = Task { await refreshOfficialIcon(in: scene) }
        guard UserDefaults.standard.bool(forKey: AlbumMediaCache.requestKey) else {
            lifecycle.phase = .active
            return
        }
        Task {
            do { try await AlbumMediaCache.shared.clearIfRequested() }
            catch { NSLog("Twelve: cache cleanup incomplete; will retry on next activation") }
            if scene.activationState == .foregroundActive { lifecycle.phase = .active }
        }
    }
    private func refreshOfficialIcon(in scene: UIScene) async {
        struct Policy: Decodable { let icon: String }
        let app = UIApplication.shared
        guard app.supportsAlternateIcons else { return }
        let url = AlbumServer.hosted.api.appendingPathComponent("app-icon")
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard response.url == url, (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count <= 1024, scene.activationState == .foregroundActive, !Task.isCancelled else { return }
            let icon = try JSONDecoder().decode(Policy.self, from: data).icon
            guard ["cat", "classic", "newyear", "springfestival", "valentine", "qingming", "labourday", "dragonboat", "qixi", "nationalday", "wintersolstice", "christmas", "birthday", "redbull"].contains(icon) else { return }
            let name = icon == "cat" ? nil : (icon == "classic" ? "Classic" : icon)
            if app.alternateIconName != name { try await app.setAlternateIconName(name) }
        } catch {
            // Retry on the next activation if offline or if the system deferred the change.
        }
    }

    func sceneWillResignActive(_ scene: UIScene) { lifecycle.phase = .inactive }
    func sceneDidEnterBackground(_ scene: UIScene) { lifecycle.phase = .background }
    func sceneDidDisconnect(_ scene: UIScene) { lifecycle.phase = .background }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        guard let incoming = contexts.first?.url else { return }
        if AlbumScanTarget(incoming) != nil { connections.handleScan(incoming) }
    }

    func scene(_ scene: UIScene, continue activity: NSUserActivity) {
        guard activity.activityType == NSUserActivityTypeBrowsingWeb, let url = activity.webpageURL else { return }
        if AlbumScanTarget(url) != nil {
            connections.handleScan(url)
        } else {
            connections.open(url)
        }
    }

}
