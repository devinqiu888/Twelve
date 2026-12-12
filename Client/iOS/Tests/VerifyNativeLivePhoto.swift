import AppKit
import AVFoundation
import ImageIO
import Photos

/// Read-only macOS check of downloaded camera originals using the same loader as the iPhone app.
@main
struct VerifyNativeLivePhoto {
    static func main() async throws {
        guard CommandLine.arguments.count == 3 else { throw CocoaError(.fileReadInvalidFileName) }
        let image = URL(fileURLWithPath: CommandLine.arguments[1])
        let movie = URL(fileURLWithPath: CommandLine.arguments[2])
        guard let source = CGImageSourceCreateWithURL(image as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let maker = properties[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any],
              let imageID = maker["17"] as? String else { throw CocoaError(.fileReadCorruptFile) }
        let metadata = try await AVURLAsset(url: movie).loadMetadata(for: .quickTimeMetadata)
        let identifier = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .quickTimeMetadataContentIdentifier).first
        guard try await identifier?.load(.stringValue) == imageID else { throw CocoaError(.fileReadCorruptFile) }
        let live = try await NativeLivePhoto.load(photo: image, movie: movie)
        let resources = PHAssetResource.assetResources(for: live)
        guard resources.contains(where: { $0.type == .photo }), resources.contains(where: { $0.type == .pairedVideo }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        print("Verified matching identifiers and a PHLivePhoto containing photo and pairedVideo resources.")
    }
}
