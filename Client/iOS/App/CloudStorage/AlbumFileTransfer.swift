import CryptoKit
import Foundation

extension TwelveAPI {
    private struct UploadDraft: Encodable {
        let id: String
        let kind: MediaKind
        let components: [String: AlbumComponent]
    }
    private struct UploadSession: Decodable { let token: String; let ready: Bool }
    private struct UploadStatus: Decodable { let partSize: Int; let parts: [String: [Int]] }
    private func cipherContext(_ album: Album.ID, _ item: String, _ part: String) -> String {
        "media/\(server.identityScope)/\(album.zone)/\(item)/\(part)"
    }

    func upload(_ files: MediaFiles, thumbnail: Data?, album: Album.ID, id: String, progress: @escaping @Sendable (Double) -> Void) async throws -> AlbumItem {
        var sources = ["original": files.original]
        if let paired = files.paired { sources["paired"] = paired }
        if files.kind == .livePhoto && files.paired == nil { throw AlbumError.invalidMedia }
        if let thumbnail, thumbnail.count <= 256 * 1024 {
            let url = files.folder.appendingPathComponent(UUID().uuidString + ".jpg")
            try thumbnail.write(to: url)
            sources["thumbnail"] = url
        }
        let pinned = try pinnedKeyID(album.zone)
        let keyID = server.isHosted || pinned != nil ? try await protection(album.zone) : nil
        var components = [String:AlbumComponent]()
        var disposable: [URL] = []
        defer { for url in disposable { try? FileManager.default.removeItem(at:url) } }
        for (name,file) in Array(sources) {
            if let keyID {
                let output = files.folder.appendingPathComponent(UUID().uuidString)
                let key = try albumKey(album.zone,keyID)
                try AlbumCipher.transform(file,to:output,key:key,context:cipherContext(album,id,name),opening:false)
                disposable.append(output)
                sources[name] = output
                let bytes = try AlbumComponent.describe(output)
                components[name] = AlbumComponent(filename:name == "thumbnail" ? "thumbnail.jpg" : file.lastPathComponent,
                                                  size:bytes.size,sha256:bytes.sha256,keyID:keyID)
            } else { components[name] = try AlbumComponent.describe(file) }
        }
        if let cover = components["thumbnail"] {
            components["thumbnail"] = AlbumComponent(filename: "thumbnail.jpg", size: cover.size, sha256: cover.sha256, keyID:keyID)
        }
        let draft = UploadDraft(id: id, kind: files.kind, components: components)
        let session = try await call(UploadSession.self, album.zone + "/uploads", method: "POST",
                                     body: JSONEncoder().encode(draft))
        let base = transfers.appendingPathComponent(album.zone).appendingPathComponent(id)
        if !session.ready {
            let (data,response) = try await AlbumHTTP.session.data(for: Self.request(base.appendingPathComponent("status"), token: session.token))
            try Self.check(response, data: data)
            let state = try JSONDecoder().decode(UploadStatus.self, from: data)
            guard (1...(32*1024*1024)).contains(state.partSize) else { throw URLError(.badServerResponse) }
            let total = max(1, components.values.reduce(0.0) { $0 + Double($1.size) })
            var transferred = 0.0
            progress(0)
            for (name,file) in sources {
                guard let component = components[name] else { throw AlbumError.invalidMedia }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                let done = Set(state.parts[name] ?? [])
                for offset in stride(from: 0, to: component.size, by: state.partSize) {
                    let number = offset/state.partSize + 1
                    let count = min(state.partSize, component.size-offset)
                    if done.contains(number) {
                        transferred += Double(count)
                        progress(transferred / total)
                        continue
                    }
                    try Task.checkCancellation()
                    try handle.seek(toOffset: UInt64(offset))
                    guard let part = try handle.read(upToCount: count), part.count == count else { throw AlbumError.invalidMedia }
                    var request = Self.request(base.appendingPathComponent("\(name)/parts/\(number)"), token: session.token, method: "PUT")
                    request.setValue(String(count), forHTTPHeaderField: "Content-Length")
                    let offsetBytes = transferred
                    let delegate = AlbumHTTP(sent: { bytes in progress((offsetBytes + min(Double(count), Double(bytes))) / total) })
                    let (body,result) = try await AlbumHTTP.session.upload(for: request, from: part, delegate: delegate)
                    try Self.check(result, data: body)
                    transferred += Double(count)
                    progress(transferred / total)
                }
            }
            let (body,result) = try await AlbumHTTP.session.data(for: Self.request(base.appendingPathComponent("complete"), token: session.token, method: "POST"))
            try Self.check(result, data: body)
        }
        return AlbumItem(id: id, kind: files.kind, filename: files.original.lastPathComponent, added: .now, components: components)
    }

    private func downloadRequest(item: AlbumItem, album: Album.ID, component: String, account: String?) async throws -> URLRequest {
        let path = album.zone + "/items/" + item.id + "/" + component
        let ticket = try await call(Token.self, path, method: "POST", downloadAccount: account)
        return Self.request(transfers.appendingPathComponent("\(album.zone)/\(item.id)/files/\(component)"), token: ticket.token)
    }

    private func downloadComponent(_ name: String, item: AlbumItem, album: Album.ID,
                                   account: String?, queue: AlbumDownloadQueue, progress: (@Sendable (Int64) -> Void)? = nil) async throws -> URL {
        let (file, response) = try await queue.fetch(request: {
            try await downloadRequest(item: item, album: album, component: name, account: account)
        }, attempt: { request in
            let delegate = AlbumHTTP(received: { bytes in
                queue.setWaiting(false)
                progress?(bytes)
            })
            return try await AlbumHTTP.session.download(for: request, delegate: delegate)
        })
        do {
            try Task.checkCancellation()
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            try Self.check(response, data: (200..<300).contains(status) ? Data() : AlbumDownloadQueue.errorBody(at: file))
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    // A missing component marker is not evidence that an official album is unprotected.
    private func readKeys(_ item: AlbumItem, album: Album.ID) async throws -> (albumProtected: Bool, decryptionKey: Data?) {
        guard let parts = item.components, let original = parts["original"] else { throw AlbumError.invalidMedia }
        let pinned = try pinnedKeyID(album.zone)
        let policy: String?
        if let pinned { policy = pinned }
        else if server.isHosted { policy = try await protection(album.zone) }
        else { policy = original.keyID }
        let key = try AlbumReadProtection.authorize(albumID: policy, componentIDs: parts.values.map(\.keyID)) {
            try albumKey(album.zone, $0)
        }
        return (policy != nil, key)
    }

    func thumbnail(_ item: AlbumItem, album: Album.ID, account: String) async throws -> Data {
        guard let info = item.components?["thumbnail"] else { throw AlbumError.invalidMedia }
        let key = "\(account)/\(server.id)/\(album.zone)/\(item.id)/\(info.sha256)"
        let protection = try await readKeys(item, album: album)
        let secret = protection.decryptionKey
        var cacheGeneration: UUID?
        if !protection.albumProtected {
            let (cached, generation) = await AlbumMediaCache.shared.lookup(key)
            if let cached { return cached }
            cacheGeneration = generation
        }
        let file = try await downloadComponent("thumbnail", item: item, album: album, account: account, queue: AlbumDownloadQueue(changed: nil))
        defer { try? FileManager.default.removeItem(at: file) }
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == info.size, info.size <= 256 * 1024 + (secret == nil ? 0 : AlbumCipher.overhead) else {
            throw AlbumError.invalidMedia
        }
        let data = try Data(contentsOf: file)
        guard data.count == info.size, SHA256.hash(data: data).hex == info.sha256 else { throw AlbumError.invalidMedia }
        if let secret {
            let dest = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at:dest) }
            try AlbumCipher.transform(file,to:dest,key:secret,context:cipherContext(album,item.id,"thumbnail"),opening:true)
            return try Data(contentsOf:dest)
        }
        if let cacheGeneration { await AlbumMediaCache.shared.store(data, key: key, generation: cacheGeneration) }
        return data
    }

    func originals(_ item: AlbumItem, album: Album.ID, waiting: (@Sendable (Bool) -> Void)? = nil,
                   progress: (@Sendable (Double) -> Void)? = nil) async throws -> MediaFiles {
        let account = server.authentication == nil ? nil : try AlbumAccountService(server: server).cacheAccount()
        let protection = try await readKeys(item, album: album)
        let secret = protection.decryptionKey
        let canCache = !protection.albumProtected || secret != nil
        let cacheAccount: String
        if let account { cacheAccount = account }
        else { cacheAccount = try await AlbumDeviceIdentity.shared.identifier(for: server.identityScope) }
        let cacheGeneration = await AlbumMediaCache.shared.originalGeneration()
        let stillSize = Double(item.components?["original"]?.size ?? 0)
        let total = stillSize + (item.kind == .livePhoto ? Double(item.components?["paired"]?.size ?? 0) : 0)
        let folder = try MediaFiles.makeFolder()
        func download(_ name: String) async throws -> URL {
            guard let info = item.components?[name] else { throw AlbumError.invalidMedia }
            let queue = AlbumDownloadQueue(changed: waiting)
            let offset = name == "paired" ? stillSize : 0
            let key = "\(cacheAccount)/\(server.id)/\(album.zone)/\(item.id)/\(name)/\(info.sha256)"
            let restored = folder.appendingPathComponent(UUID().uuidString)
            let temp: URL
            if canCache, await AlbumMediaCache.shared.restoreOriginal(key, to: restored) {
                // Recheck current download access even when the transfer bytes are already local.
                _ = try await downloadRequest(item: item, album: album, component: name, account: account)
                try Task.checkCancellation()
                temp = restored
            } else {
                temp = try await downloadComponent(name, item: item, album: album, account: account, queue: queue) { bytes in
                    progress?(min(1, (offset + Double(bytes)) / max(1, total)))
                }
            }
            defer { try? FileManager.default.removeItem(at: temp) }
            let bytes = try AlbumComponent.describe(temp)
            guard bytes.size == info.size, bytes.sha256 == info.sha256 else {
                if temp == restored { await AlbumMediaCache.shared.remove([key]) }
                throw AlbumError.invalidMedia
            }
            if canCache && temp != restored {
                await AlbumMediaCache.shared.storeOriginal(temp, key: key, size: bytes.size, generation: cacheGeneration)
            }
            progress?(min(1, (offset + Double(bytes.size)) / max(1, total)))
            let dir = folder.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = MediaFiles.url(in: dir, name: info.filename)
            if let secret {
                try AlbumCipher.transform(temp,to:dest,key:secret,context:cipherContext(album,item.id,name),opening:true)
            } else { try FileManager.default.moveItem(at: temp, to: dest) }
            return dest
        }
        do {
            let original = try await download("original")
            let paired = item.kind == .livePhoto ? try await download("paired") : nil
            return MediaFiles(folder: folder, kind: item.kind, original: original, paired: paired)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}
