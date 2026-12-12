import Foundation

@main
struct VerifyMediaCache {
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cache-test-" + UUID().uuidString)
        let caches = root.appendingPathComponent("Caches")
        let temp = root.appendingPathComponent("tmp")
        let prefs = "Twelve.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: prefs)!
        defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: prefs) }
        func fixture(_ url: URL) throws -> URL {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
            return url
        }
        func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
        let store = AlbumMediaCache(caches: caches, temporary: temp)
        let index = try fixture(caches.appendingPathComponent("Albums-" + String(repeating: "b", count: 64) + "/library"))
        let unrelated = try fixture(caches.appendingPathComponent("Albums-private/metadata"))
        let target = try fixture(root.appendingPathComponent("SystemPhotos/original.mov"))
        let stage = AlbumMediaCache.stagingRoot(in: temp)
        let live = try fixture(stage.appendingPathComponent(AlbumMediaCache.runID + "/item/paired.mov"))
        let movie = try fixture(stage.appendingPathComponent(UUID().uuidString + "/item/original.mov"))
        let legacy = temp.appendingPathComponent(UUID().uuidString)
        let oldPhoto = try fixture(legacy.appendingPathComponent("original/IMG.HEIC"))
        let oldMotion = try fixture(legacy.appendingPathComponent("paired/IMG.MOV"))
        let otherImage = try fixture(temp.appendingPathComponent(UUID().uuidString + "/unrelated.jpg"))
        try fm.createSymbolicLink(at: caches.appendingPathComponent("Albums-" + String(repeating: "a", count: 64)),
                                  withDestinationURL: target.deletingLastPathComponent())
        let (_, ticket) = await store.lookup("preview")
        await store.store(Data([42]), key: "preview", generation: ticket)
        await store.storeOriginal(live, key: "paired", size: 1, generation: ticket)
        let reopened = root.appendingPathComponent("reopened.mov")
        let hit = await AlbumMediaCache(caches: caches, temporary: temp).restoreOriginal("paired", to: reopened)
        precondition(hit)
        defaults.set("keep", forKey: "album.active-server.v1")
        try await store.clearIfRequested(defaults: defaults)
        precondition(exists(index) && exists(movie), "disabled must be a no-op")
        defaults.set(true, forKey: AlbumMediaCache.requestKey)
        try await store.clearIfRequested(defaults: defaults)
        let afterClear = await store.restoreOriginal("paired", to: root.appendingPathComponent("after.mov"))
        precondition(!afterClear && exists(reopened))
        let previews = caches.appendingPathComponent("FriendAlbumThumbnails")
        precondition(!exists(previews) && !exists(index) && !exists(movie) && !exists(oldPhoto) && !exists(oldMotion))
        precondition(exists(live) && exists(unrelated) && exists(target) && exists(otherImage))
        await store.store(Data([42]), key: "preview", generation: ticket)
        let (removed, _) = await store.lookup("preview")
        precondition(removed == nil && !exists(previews), "pre-clear transfers cannot restore old cache")
        precondition(!defaults.bool(forKey: AlbumMediaCache.requestKey) && defaults.string(forKey: "album.active-server.v1") == "keep")
        let (_, fresh) = await store.lookup("new")
        await store.store(Data([2]), key: "new", generation: fresh)
        try await store.clearIfRequested(defaults: defaults)
        precondition(exists(previews), "cleanup must not repeat on later activations")
        print("Verified one-shot purge, originals, Live Photo pair, videos, memory, disk and active-file isolation.")
    }
}
