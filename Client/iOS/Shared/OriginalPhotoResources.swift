import Foundation
import Photos

/// File-based PhotoKit operations shared by the group album and the standalone friend album.
enum OriginalPhotoResources {
    nonisolated static func export(_ resource: PHAssetResource, to file: URL) async throws {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    nonisolated static func add(_ type: PHAssetResourceType, file: URL, filename: String, to request: PHAssetCreationRequest) {
        let options = PHAssetResourceCreationOptions()
        options.originalFilename = filename
        request.addResource(with: type, fileURL: file, options: options)
    }
}
