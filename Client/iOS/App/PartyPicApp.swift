import CloudKit
import GoogleSignIn
import SwiftUI
import UIKit

@main
final class PartyPicApp: UIResponder, UIApplicationDelegate {}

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

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: AlbumStartView(connections: connections).environmentObject(lifecycle))
        self.window = window
        window.makeKeyAndVisible()
        if let activity = options.userActivities.first(where: { $0.activityType == NSUserActivityTypeBrowsingWeb }) {
            self.scene(scene, continue: activity)
        } else if let metadata = options.cloudKitShareMetadata { accept(metadata) }
        else { self.scene(scene, openURLContexts: options.urlContexts) }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        guard UserDefaults.standard.bool(forKey: AlbumMediaCache.requestKey) else {
            lifecycle.phase = .active
            return
        }
        Task {
            do { try await AlbumMediaCache.shared.clearIfRequested() }
            catch { NSLog("PartyPic: cache cleanup incomplete; will retry on next activation") }
            if scene.activationState == .foregroundActive { lifecycle.phase = .active }
        }
    }
    func sceneWillResignActive(_ scene: UIScene) { lifecycle.phase = .inactive }
    func sceneDidEnterBackground(_ scene: UIScene) { lifecycle.phase = .background }
    func sceneDidDisconnect(_ scene: UIScene) { lifecycle.phase = .background }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        guard let incoming = contexts.first?.url else { return }
        if GIDSignIn.sharedInstance.handle(incoming) { return }
        if AlbumScanTarget(incoming) != nil { connections.handleScan(incoming) }
    }

    func scene(_ scene: UIScene, continue activity: NSUserActivity) {
        guard activity.activityType == NSUserActivityTypeBrowsingWeb, let url = activity.webpageURL else { return }
        if let api = AlbumServer.setupAddress(from: url) {
            connections.beginSetup(.link(api))
        } else {
            connections.open(url)
        }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        accept(metadata)
    }

    private func accept(_ metadata: CKShare.Metadata) {
        connections.open(metadata)
    }
}
