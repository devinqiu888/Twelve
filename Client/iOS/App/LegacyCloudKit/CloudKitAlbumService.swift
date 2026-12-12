import CloudKit
import Foundation

struct CloudKitAlbumService {
    let container = CKContainer.default()
    private let zonePrefix = "FriendAlbum-"

    private func db(_ id: Album.ID) -> CKDatabase {
        id.shared ? container.sharedCloudDatabase : container.privateCloudDatabase
    }

    private func album(_ root: CKRecord, shared: Bool) throws -> Album {
        guard root.recordType == "FriendAlbum", let title = root["title"] as? String else { throw AlbumError.link }
        let zone = root.recordID.zoneID
        return Album(id: .init(zone: zone.zoneName, owner: zone.ownerName, shared: shared),
                     title: title, created: root.creationDate ?? .now)
    }

    func albums() async throws -> [Album] {
        var result: [Album] = []
        for shared in [false, true] {
            let database = shared ? container.sharedCloudDatabase : container.privateCloudDatabase
            let zones = try await database.allRecordZones().filter { $0.zoneID.zoneName.hasPrefix(zonePrefix) }
            for zone in zones {
                let id = CKRecord.ID(recordName: "album", zoneID: zone.zoneID)
                do {
                    let root = try await database.record(for: id)
                    result.append(try album(root, shared: shared))
                } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
                    continue
                }
            }
        }
        return result.sorted { $0.created > $1.created }
    }

    func inviteURL(for id: Album.ID) async throws -> URL {
        let database = db(id)
        let root = try await database.record(for: id.root)
        guard let ref = root.share, let share = try await database.record(for: ref.recordID) as? CKShare,
              let url = share.url else { throw AlbumError.link }
        return url
    }

    func metadata(for url: URL) async throws -> CKShare.Metadata {
        try await container.shareMetadata(for: url)
    }

    func open(_ metadata: CKShare.Metadata) async throws -> Album {
        guard metadata.containerIdentifier == container.containerIdentifier,
              let rootID = metadata.hierarchicalRootRecordID,
              rootID.zoneID.zoneName.hasPrefix(zonePrefix), rootID.recordName == "album" else { throw AlbumError.link }
        let shared = metadata.participantRole != .owner
        if shared && metadata.participantStatus != .accepted {
            _ = try await container.accept(metadata)
        }
        let id = Album.ID(zone: rootID.zoneID.zoneName,
                          owner: shared ? rootID.zoneID.ownerName : CKCurrentUserDefaultName, shared: shared)
        return try await album(db(id).record(for: id.root), shared: shared)
    }

    func items(in id: Album.ID) async throws -> [AlbumItem] {
        var items: [String: AlbumItem] = [:]
        var token: CKServerChangeToken?
        while true {
            let page = try await db(id).recordZoneChanges(inZoneWith: id.zoneID, since: token,
                desiredKeys: ["kind", "filename", "thumbnail"], resultsLimit: 60)
            for entry in page.modificationResultsByID.values {
                let record = try entry.get().record
                if record.recordType == "FriendAlbumMedia" {
                    items[record.recordID.recordName] = try AlbumItem(record)
                }
            }
            for deleted in page.deletions { items.removeValue(forKey: deleted.recordID.recordName) }
            guard page.moreComing else { break }
            token = page.changeToken
        }
        return items.values.sorted { $0.added > $1.added }
    }

    func upload(_ files: MediaFiles, thumbnail: Data?, to id: Album.ID, itemID: String) async throws -> AlbumItem {
        let record = CKRecord(recordType: "FriendAlbumMedia", recordID: .init(recordName: itemID, zoneID: id.zoneID))
        record.parent = CKRecord.Reference(recordID: id.root, action: .none)
        record["kind"] = files.kind.rawValue
        record["filename"] = files.original.lastPathComponent
        record["original"] = CKAsset(fileURL: files.original)
        record["thumbnail"] = thumbnail
        if let paired = files.paired {
            record["paired"] = CKAsset(fileURL: paired)
            record["pairedName"] = paired.lastPathComponent
        }
        do {
            return try await AlbumItem(db(id).save(record))
        } catch let error as CKError where error.code == .serverRecordChanged {
            // A retry can arrive after the first save succeeded on the server.
            return try await AlbumItem(db(id).record(for: record.recordID))
        }
    }

    func originals(for item: AlbumItem, in id: Album.ID) async throws -> MediaFiles {
        let recordID = CKRecord.ID(recordName: item.id, zoneID: id.zoneID)
        let record = try await db(id).record(for: recordID)
        guard let original = (record["original"] as? CKAsset)?.fileURL else { throw AlbumError.invalidMedia }
        let folder = try MediaFiles.makeFolder()
        do {
            let file = MediaFiles.url(in: folder, name: item.filename)
            try FileManager.default.copyItem(at: original, to: file)
            var paired: URL?
            if item.kind == .livePhoto {
                guard let source = (record["paired"] as? CKAsset)?.fileURL,
                      let name = record["pairedName"] as? String else { throw AlbumError.invalidMedia }
                let movie = MediaFiles.url(in: folder, name: name)
                try FileManager.default.copyItem(at: source, to: movie)
                paired = movie
            }
            return MediaFiles(folder: folder, kind: item.kind, original: file, paired: paired)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}
