import Foundation
import Photos
import UIKit

final class MediaFiles {
    let folder: URL
    let kind: MediaKind
    let original: URL
    let paired: URL?

    init(folder: URL, kind: MediaKind, original: URL, paired: URL?) {
        self.folder = folder
        self.kind = kind
        self.original = original
        self.paired = paired
    }

    deinit { discard() }

    func discard() { try? FileManager.default.removeItem(at: folder) }

    static func makeFolder() throws -> URL {
        let dir = AlbumMediaCache.stagingRoot(in: FileManager.default.temporaryDirectory)
            .appendingPathComponent(AlbumMediaCache.runID, isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func url(in folder: URL, name: String) -> URL {
        let basename = (name as NSString).lastPathComponent
        let valid = !["", ".", "..", "/"].contains(basename)
        return folder.appendingPathComponent(valid ? basename : UUID().uuidString)
    }
}

enum PhotoLibraryService {
    static func authorize(_ level: PHAccessLevel) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: level)
        guard status == .authorized || status == .limited else {
            throw level == .addOnly ? AlbumError.saveAccess : AlbumError.access
        }
    }

    static func prepare(assetID: String, itemID: UUID) async throws -> (MediaFiles, Data?) {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            throw AlbumError.selectAgain
        }
        let kind: MediaKind = asset.mediaType == .video ? .video :
            (asset.mediaSubtypes.contains(.photoLive) ? .livePhoto : .photo)
        let resources = PHAssetResource.assetResources(for: asset)
        guard let original = resources.first(where: { $0.type == (kind == .video ? .video : .photo) }) else {
            throw AlbumError.invalidMedia
        }

        let folder = try MediaFiles.makeFolder()
        do {
            let file = try await export(original, into: folder, itemID: itemID)
            var paired: URL?
            if kind == .livePhoto {
                guard let resource = resources.first(where: { $0.type == .pairedVideo }) else { throw AlbumError.invalidMedia }
                let motion = folder.appendingPathComponent("paired", isDirectory: true)
                try FileManager.default.createDirectory(at: motion, withIntermediateDirectories: true)
                paired = try await export(resource, into: motion, itemID: itemID, paired: true)
            }
            let files = MediaFiles(folder: folder, kind: kind, original: file, paired: paired)
            return (files, await thumbnail(of: asset))
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private static func export(_ resource: PHAssetResource, into folder: URL, itemID: UUID, paired: Bool = false) async throws -> URL {
        let name = AlbumFilename.make(itemID, source: resource.originalFilename, uti: resource.uniformTypeIdentifier, paired: paired)
        let file = folder.appendingPathComponent(name)
        try await OriginalPhotoResources.export(resource, to: file)
        return file
    }

    private static func thumbnail(of asset: PHAsset) async -> Data? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 400, height: 400),
                                                   contentMode: .aspectFit, options: options) { image, info in
                if info?[PHImageResultIsDegradedKey] as? Bool == true { return }
                continuation.resume(returning: image?.jpegData(compressionQuality: 0.72))
            }
        }
    }

    static func save(_ files: MediaFiles) async throws {
        if files.kind == .livePhoto { _ = try await NativeLivePhoto.load(photo: files.original, movie: files.paired) }
        try await authorize(.addOnly)
        try Task.checkCancellation()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            func add(_ type: PHAssetResourceType, _ url: URL) {
                OriginalPhotoResources.add(type, file: url, filename: url.lastPathComponent, to: request)
            }
            add(files.kind == .video ? .video : .photo, files.original)
            if let paired = files.paired { add(.pairedVideo, paired) }
        }
    }
}
