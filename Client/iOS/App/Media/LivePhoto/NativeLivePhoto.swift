#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Photos

enum NativeLivePhoto {
    /// PhotoKit reads the embedded pairing metadata from the two original resources.
    static func load(photo: URL, movie: URL?) async throws -> PHLivePhoto {
        guard let movie else { throw CocoaError(.fileReadCorruptFile) }
        return try await withCheckedThrowingContinuation { continuation in
            PHLivePhoto.request(withResourceFileURLs: [photo, movie], placeholderImage: nil,
                                targetSize: .zero, contentMode: .aspectFit) { livePhoto, info in
                if info[PHLivePhotoInfoIsDegradedKey] as? Bool == true { return }
                if let livePhoto { continuation.resume(returning: livePhoto) }
                else {
                    continuation.resume(throwing: info[PHLivePhotoInfoErrorKey] as? Error ?? CocoaError(.fileReadCorruptFile))
                }
            }
        }
    }
}
