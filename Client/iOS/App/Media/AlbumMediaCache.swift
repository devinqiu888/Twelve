import CryptoKit
import Foundation
import UniformTypeIdentifiers

actor AlbumMediaCache {
    static let shared = AlbumMediaCache()
    static let requestKey = "Twelve.clearMediaCacheOnOpen"
    // Active operations own their folders until MediaFiles.discard(), including during a purge.
    static let runID = UUID().uuidString
    static func stagingRoot(in temporary: URL) -> URL {
        temporary.appendingPathComponent("TwelveMedia", isDirectory: true)
    }

    private let caches: URL
    private let temporary: URL
    private let entries = NSCache<NSString, NSData>()
    private var generation = UUID()
    private let fm = FileManager.default

    init(caches: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0],
         temporary: URL = FileManager.default.temporaryDirectory) {
        self.caches = caches
        self.temporary = temporary
        entries.totalCostLimit = 24 * 1024 * 1024
    }

    private var previews: URL { caches.appendingPathComponent("FriendAlbumThumbnails", isDirectory: true) }
    private func file(_ key: String) -> URL {
        previews.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    private var originals: URL { caches.appendingPathComponent("FriendAlbumOriginals", isDirectory: true) }
    private let originalLimit = 256 * 1024 * 1024

    private func originalFile(_ key: String) -> URL {
        originals.appendingPathComponent(file(key).lastPathComponent)
    }

    func originalGeneration() -> UUID { generation }

    func restoreOriginal(_ key: String, to destination: URL) -> Bool {
        let source = originalFile(key)
        do {
            try fm.linkItem(at: source, to: destination)
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: source.path)
            return true
        } catch { return false }
    }

    func storeOriginal(_ source: URL, key: String, size: Int, generation ticket: UUID) {
        guard ticket == generation, size <= originalLimit else { return }
        do {
            try fm.createDirectory(at: originals, withIntermediateDirectories: true)
            let destination = originalFile(key)
            if fm.fileExists(atPath: destination.path) { return }
            let urls = try fm.contentsOfDirectory(at: originals, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
            let files = try urls.map { url in
                (url, try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]))
            }
            var total = files.reduce(size) { $0 + ($1.1.fileSize ?? 0) }
            for (url, values) in files.sorted(by: { ($0.1.contentModificationDate ?? .distantPast) < ($1.1.contentModificationDate ?? .distantPast) }) {
                if total <= originalLimit { break }
                try fm.removeItem(at: url)
                total -= values.fileSize ?? 0
            }
            try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: source.path)
            try fm.linkItem(at: source, to: destination)
        } catch { return }
    }

    func lookup(_ key: String) -> (Data?, UUID) {
        if let data = entries.object(forKey: key as NSString) { return (data as Data, generation) }
        let data = try? Data(contentsOf: file(key))
        if let data { entries.setObject(data as NSData, forKey: key as NSString, cost: data.count) }
        return (data, generation)
    }

    func store(_ data: Data, key: String, generation ticket: UUID) {
        guard ticket == generation else { return }
        entries.setObject(data as NSData, forKey: key as NSString, cost: data.count)
        try? fm.createDirectory(at: previews, withIntermediateDirectories: true)
        try? data.write(to: file(key), options: [.atomic, .completeFileProtection])
    }

    func remove(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        generation = UUID()
        for key in keys {
            entries.removeObject(forKey: key as NSString)
            try? fm.removeItem(at: file(key))
            try? fm.removeItem(at: originalFile(key))
        }
    }

    func clearIfRequested(defaults: UserDefaults = .standard) throws {
        guard defaults.bool(forKey: Self.requestKey) else { return }
        generation = UUID()
        entries.removeAllObjects()
        for dir in try directories(in: caches) {
            let name = dir.lastPathComponent
            let hash = name.dropFirst("Albums-".count)
            if name == previews.lastPathComponent || name == originals.lastPathComponent ||
                (name.hasPrefix("Albums-") && hash.count == 64 && hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })) {
                try fm.removeItem(at: dir)
            }
        }
        for dir in try directories(in: Self.stagingRoot(in: temporary))
            where UUID(uuidString: dir.lastPathComponent) != nil && dir.lastPathComponent != Self.runID {
            try fm.removeItem(at: dir)
        }
        // Earlier releases put media directly in tmp/<UUID>. Leave unrelated SDK scratch files alone.
        for dir in try directories(in: temporary) where UUID(uuidString: dir.lastPathComponent) != nil {
            let children = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let mediaOnly = try children.allSatisfy { child in
                let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isSymbolicLink != true else { return false }
                if values.isDirectory == true { return ["original", "paired"].contains(child.lastPathComponent) }
                guard let type = UTType(filenameExtension: child.pathExtension) else { return false }
                return type.conforms(to: .image) || type.conforms(to: .movie)
            }
            let hasTwelveLayout = children.contains {
                $0.lastPathComponent == "original" || $0.lastPathComponent == "paired" ||
                $0.lastPathComponent.hasPrefix("Twelve-")
            }
            if hasTwelveLayout && mediaOnly { try fm.removeItem(at: dir) }
        }
        defaults.removeObject(forKey: Self.requestKey)
    }

    private func directories(in root: URL) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        do {
            let values = try root.resourceValues(forKeys: keys)
            guard values.isDirectory == true, values.isSymbolicLink != true else { return [] }
            return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)).filter {
                let v = try $0.resourceValues(forKeys: keys)
                return v.isDirectory == true && v.isSymbolicLink != true
            }
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile || e.code == .fileNoSuchFile { return [] }
    }
}
