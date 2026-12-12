import Foundation
import UniformTypeIdentifiers

enum AlbumFilename {
    static func make(_ itemID: UUID, source: String, uti: String, paired: Bool = false) -> String {
        let stem = "PartyPic-" + itemID.uuidString.lowercased() + (paired ? "-motion" : "")
        let ext = (source as NSString).pathExtension.lowercased()
        if ext.range(of: "^[a-z0-9]{1,12}$", options: .regularExpression) != nil { return stem + "." + ext }
        return UTType(uti)?.preferredFilenameExtension.map { stem + "." + $0 } ?? stem
    }
}
