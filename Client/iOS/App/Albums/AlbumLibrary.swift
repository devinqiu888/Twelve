import Combine
import Foundation

@MainActor
final class AlbumLibrary: ObservableObject {
    @Published private(set) var albums: [Album] = []
    @Published var invitation: AlbumInvitation?
    @Published private(set) var applications: [AlbumApplicationStatus] = []
    @Published var path: [Album] = []
    @Published var message: String?
    @Published private(set) var loading = false
    @Published private(set) var hasLoadedList = false
    @Published private(set) var listError: String?
    @Published private(set) var coverRevision = UUID()
    @Published private(set) var liveConnected = false
    private var socketRun = UUID()
    @Published private(set) var memberChange: String?
    @Published private(set) var memberRevision = UUID()
    @Published private(set) var deletionCapabilities: AlbumServer.Capabilities?
    @Published private(set) var deletedPhoto: DeletedPhoto?
    struct DeletedPhoto: Equatable {
        let album: String
        let photo: String
    }
    private var checkingCapabilities = false
    private var deleting: Set<String> = []
    private struct PendingDeletion: Codable {
        let key: UUID
        let started: Date
        let condition: String?
    }
    private var recentEvents: [String] = []
    let service: AlbumService

    @MainActor struct Transfers {
        let uploads = AlbumUploads()
        let saves = AlbumBatchSave()
    }
    private var jobs: [String: Transfers] = [:]

    func transfers(for id: Album.ID) -> Transfers {
        if let existing = jobs[id.zone] { return existing }
        let new = Transfers()
        jobs[id.zone] = new
        return new
    }

    private func cancelTransfers() {
        for job in jobs.values { job.uploads.discard(); job.saves.revokeAccess() }
        jobs.removeAll()
    }

    func startUploads(in id: Album.ID) {
        guard let job = jobs[id.zone], album(with: id)?.mediaAccess.canUpload == true else { return }
        job.uploads.start({ [weak self] entry, progress in
            guard let self else { throw CancellationError() }
            let (files, thumbnail) = try await PhotoLibraryService.prepare(assetID: entry.asset, itemID: entry.id)
            defer { files.discard() }
            try Task.checkCancellation()
            guard album(with: id)?.mediaAccess.canUpload == true else { throw CancellationError() }
            markPhotoSeen(album: id.zone, id: entry.id.uuidString)
            let item = try await service.upload(files, thumbnail: thumbnail, to: id, itemID: entry.id.uuidString, progress: progress)
            try Task.checkCancellation()
            if var cached: [AlbumItem] = read(id.zone) {
                cached.removeAll { $0.id == item.id }
                cached.insert(item, at: 0)
                write(cached, key: id.zone)
            }
            coverRevision = UUID()
        }, background: AlbumUploadBackground(), onFailure: { [weak self] error in
            if (error as? AlbumHTTPError)?.accessMayHaveChanged == true { await self?.refresh() }
        })
    }

    init(server: AlbumServer) {
        service = AlbumService(cloud: TwelveAPI(server: server))
        deletionCapabilities = server.capabilities
    }

    private var account: String?
    private var revision = UUID()
    private var openRequest = UUID()
    private var refreshInFlight = false

    private var cache: URL? {
        guard let account else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Albums-" + account, isDirectory: true)
    }

    func leaveServer() {
        cancelTransfers()
        revision = UUID()
        openRequest = UUID()
        albums = []
        path = []
        applications = []
        invitation = nil
        account = nil
        hasLoadedList = false
        listError = nil
        socketRun = UUID()
        liveConnected = false
        recentEvents = []
        refreshInFlight = false
        loading = false
    }

    private func identify() async throws {
        if account != nil { return }
        let revision = self.revision
        let value = try await service.account()
        try Task.checkCancellation()
        guard self.revision == revision else { throw CancellationError() }
        if account == value { return }
        account = value
        albums = (read("library") ?? []).filter { $0.id.cloudStorage == true }
    }

    func read<T: Decodable>(_ key: String) -> T? {
        guard let url = cache?.appendingPathComponent(key), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func write<T: Encodable>(_ value: T, key: String) {
        guard let cache, let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? data.write(to: cache.appendingPathComponent(key), options: [.atomic, .completeFileProtection])
    }

    func cachedCover(for album: Album) -> AlbumItem? {
        guard album.id.cloudStorage == true else { return nil }
        let items: [AlbumItem]? = read(album.id.zone)
        return items?.first { $0.components?["thumbnail"] != nil } ?? read("cover-" + album.id.zone)
    }

    func fetchCover(for album: Album) async throws -> AlbumItem? {
        guard album.id.cloudStorage == true else { return nil }
        let coverTicket = coverRevision
        let item = try await service.cloud.cover(album.id)
        try Task.checkCancellation()
        guard coverTicket == coverRevision, albums.contains(where: { $0.id.identifies(album.id) }) else { throw CancellationError() }
        write(item, key: "cover-" + album.id.zone)
        return item
    }

    func refresh(quiet: Bool = false) async {
        if quiet && refreshInFlight { return }
        if deletionCapabilities == nil, !checkingCapabilities {
            checkingCapabilities = true
            Task {
                defer { checkingCapabilities = false }
                if let server = try? await AlbumServer.discover(service.cloud.server.id) {
                    deletionCapabilities = server.capabilities ?? .init()
                }
            }
        }
        let ticket = UUID()
        revision = ticket
        refreshInFlight = true
        loading = !quiet && albums.isEmpty
        defer { if revision == ticket { refreshInFlight = false; loading = false } }
        do {
            try await identify()
            let result = try await service.albums()
            guard revision == ticket, !Task.isCancelled else { return }
            #if DEBUG
            if !hasLoadedList { print("Twelve: initial album list received, count=\(result.count)") }
            #endif
            hasLoadedList = true
            listError = nil
            for (zone, job) in jobs {
                let album = result.first { $0.id.zone == zone }
                let access = album?.mediaAccess
                if access?.canUpload != true, !job.uploads.remaining.isEmpty { job.uploads.discard() }
                let canDelete = AlbumDestructiveAction.canDeletePhotos(in: album, capabilities: deletionCapabilities)
                if access?.canDownload != true, job.saves.status != nil || (job.saves.selecting && !canDelete) {
                    job.saves.revokeAccess()
                }
            }
            let removed = albums.filter { old in !result.contains { $0.id.identifies(old.id) } }
            for album in removed { invalidateDeletion(album: album.id.zone, photo: nil) }
            if result != albums {
                albums = result
                write(result, key: "library")
            }
            if !quiet { coverRevision = UUID() }
            if let selected = path.first, selected.id.cloudStorage == true, !result.contains(where: { $0.id.identifies(selected.id) }) { path = [] }
            do {
                let statuses = try await service.cloud.myApplications()
                if revision == ticket && !Task.isCancelled { applications = statuses }
            } catch let error as AlbumHTTPError where error.status == 404 {
                if revision == ticket { applications = [] }
            }
        } catch {
            guard revision == ticket, !AlbumForegroundSync.cancelled(error) else { return }
            if albums.isEmpty && !hasLoadedList {
                listError = albumErrorMessage(error)
            } else if !quiet {
                message = albumErrorMessage(error)
            }
        }
    }

    func album(with id: Album.ID) -> Album? { albums.first { $0.id.identifies(id) } }

    func delete(_ action: AlbumDestructiveAction, album id: Album.ID, item: AlbumItem? = nil) async throws {
        let current = album(with: id)
        let allowed = item.map { AlbumDestructiveAction.forPhoto($0, album: current, capabilities: deletionCapabilities) }
            ?? AlbumDestructiveAction.forAlbum(current, capabilities: deletionCapabilities)
        guard action == allowed, let account else {
            throw AlbumHTTPError(status: 403, errorDescription: L10n.text("权限或成员资格已变更，请重新确认。"))
        }
        let slot = "Twelve.deletion/" + account + "/" + service.cloud.server.identityScope + "/" + id.zone + "/" + action.state + (action.photoID ?? "")
        guard deleting.insert(slot).inserted else { throw CancellationError() }
        defer { deleting.remove(slot) }
        let defaults = UserDefaults.standard
        let now = Date()
        // Keep ambiguous failures across sheet dismissal and app restart, scoped to the same membership generation.
        var pending = defaults.data(forKey: slot).flatMap { try? JSONDecoder().decode(PendingDeletion.self, from: $0) }
        if let pending, pending.condition == action.condition,
           now.timeIntervalSince(pending.started) >= 7 * 86400 {
            defaults.removeObject(forKey: slot)
            await refresh()
            throw AlbumHTTPError(status: 409, errorDescription: L10n.text("操作回执已过期。请刷新后重新确认。"))
        }
        if pending?.condition != action.condition {
            pending = nil
        }
        let operation = pending ?? PendingDeletion(key: UUID(), started: now, condition: action.condition)
        defaults.set(try JSONEncoder().encode(operation), forKey: slot)
        do {
            _ = try await service.cloud.delete(action, album: id, key: operation.key, account: account)
        } catch {
            if !AlbumDestructiveAction.retryable(error) {
                defaults.removeObject(forKey: slot)
                if self.account == account {
                    if (error as? AlbumHTTPError)?.code == "PHOTO_NOT_FOUND" {
                        invalidateDeletion(album: id.zone, photo: action.photoID)
                    }
                    await refresh()
                }
            }
            throw error
        }
        defaults.removeObject(forKey: slot)
        guard self.account == account else { return }
        invalidateDeletion(album: id.zone, photo: action.photoID)
        if action.photoID == nil {
            albums.removeAll { $0.id.identifies(id) }
            write(albums, key: "library")
            if path.first?.id.identifies(id) == true { path = [] }
        }
        await refresh()
    }

    private func invalidateDeletion(album zone: String, photo: String?) {
        let cached: [AlbumItem] = read(zone) ?? []
        let cover: AlbumItem? = read("cover-" + zone)
        if let account {
            let server = service.cloud.server.id
            let keys = (cached + [cover].compactMap { $0 }).flatMap { item -> [String] in
                guard photo == nil || item.id == photo else { return [] }
                let prefix = "\(account)/\(server)/\(zone)/\(item.id)/"
                return (item.components ?? [:]).map { name, info in
                    prefix + (name == "thumbnail" ? "" : name + "/") + info.sha256
                }
            }
            Task { await AlbumMediaCache.shared.remove(keys) }
        }
        if let coverURL = cache?.appendingPathComponent("cover-" + zone) {
            try? FileManager.default.removeItem(at: coverURL)
        }
        coverRevision = UUID()
        if let photo {
            write(cached.filter { $0.id != photo }, key: zone)
            jobs[zone]?.saves.invalidate(photo)
            deletedPhoto = .init(album: zone, photo: photo)
        } else {
            if let albumURL = cache?.appendingPathComponent(zone) { try? FileManager.default.removeItem(at: albumURL) }
            if let job = jobs.removeValue(forKey: zone) {
                job.uploads.discard()
                job.saves.revokeAccess()
            }
        }
    }

    func markPhotoSeen(album: String, id: String) {
        let key = album + "/" + id
        guard !recentEvents.contains(key) else { return }
        recentEvents.append(key)
        if recentEvents.count > 128 { recentEvents.removeFirst() }
    }

    func listen() async {
        let run = UUID()
        socketRun = run
        defer { if socketRun == run { liveConnected = false } }
        await service.cloud.listen(disconnected: { [weak self] in
            if self?.socketRun == run { self?.liveConnected = false }
        }) { [weak self] event in
            guard let self, socketRun == run, !Task.isCancelled else { return }
            if event.state == "deleted", let zone = event.album, UUID(uuidString: zone) != nil,
               let photo = event.id, UUID(uuidString: photo) != nil {
                invalidateDeletion(album: zone, photo: photo)
                await refresh()
                return
            }
            if event.type == "ready" || event.type == "members" {
                if event.type == "ready" { liveConnected = true }
                if event.type == "members" {
                    memberChange = event.album
                    memberRevision = UUID()
                }
                await refresh(quiet: true)
                return
            }
            guard event.type == "photo", let zone = event.album, UUID(uuidString: zone) != nil,
                  let id = event.id, UUID(uuidString: id) != nil else { return }
            let key = zone + "/" + id
            guard !recentEvents.contains(key) else { return }
            await refresh(quiet: true)
            guard !Task.isCancelled, let album = albums.first(where: { $0.id.zone == zone && $0.id.cloudStorage == true }) else { return }
            // Always authorize the metadata read, even when the thumbnail itself is cached.
            do {
                let item = try await service.cloud.call(TwelveAPI.MediaDTO.self, zone + "/items/" + id).item()
                guard item.id == id else { return }
                _ = await service.thumbnail(item, album: album.id)
                try Task.checkCancellation()
                guard self.album(with: album.id) != nil else { return }
                markPhotoSeen(album: zone, id: id)
            } catch { /* The foreground reconciliation remains authoritative. */ }
        }
    }

    func open(create title: String? = nil, settings: AlbumCreationSettings = .init(), encrypted: Bool = false, url: URL? = nil) async {
        let ticket = UUID()
        openRequest = ticket
        do {
            // Account validation can overlap the foreground refresh.
            let user = try await service.account()
            guard openRequest == ticket else { return }
            if account != user {
                cancelTransfers()
                account = user
                albums = (read("library") ?? []).filter { $0.id.cloudStorage == true }
                path = []
            }
            let album: Album
            if let title {
                album = try await service.create(title: title, mode: settings.initialMode, encrypted: encrypted)
                let warnings = await settings.apply(to: album.id, api: service.cloud)
                if openRequest == ticket, !warnings.isEmpty {
                    message = L10n.text("相册已创建，无需重复创建。\n") + warnings.joined(separator: "\n") + L10n.text("\n可在相册管理中调整。")
                }
            } else if let url {
                if let code = service.cloud.server.invitationCode(url) {
                    let preview = try await service.cloud.preview(code)
                    guard openRequest == ticket else { return }
                    if preview.status != .joined {
                        invitation = AlbumInvitation(url: url, code: code, preview: preview)
                        return
                    }
                }
                album = try await service.open(url)
            } else { throw AlbumError.link }
            guard openRequest == ticket else { return }
            show(album)
        } catch {
            if openRequest == ticket && !AlbumForegroundSync.cancelled(error) { message = albumErrorMessage(error) }
        }
    }

    func inviteClosed(_ request: AlbumInvitation) {
        if invitation?.id == request.id { invitation = nil }
    }

    func apply(_ request: AlbumInvitation, name: String, note: String) async throws {
        let ticket = openRequest
        let status: AlbumJoinStatus = request.preview.legacy ? .joined : try await service.cloud.apply(request, name: name, note: note)
        guard openRequest == ticket, invitation?.id == request.id else { return }
        if status == .joined {
            let album = try await service.cloud.join(request.url)
            guard openRequest == ticket, invitation?.id == request.id else { return }
            invitation = nil
            show(album)
        } else {
            invitation = nil
            await refresh()
            if openRequest == ticket && status == .removed { message = status.title }
        }
    }

    private func show(_ album: Album) {
        revision = UUID()
        refreshInFlight = false
        loading = false
        albums.removeAll { $0.id.identifies(album.id) }
        albums.insert(album, at: 0)
        write(albums.filter { $0.id.cloudStorage == true }, key: "library")
        path = [album]
    }
}
