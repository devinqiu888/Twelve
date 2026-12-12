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
        }, onFailure: { [weak self] error in
            if (error as? AlbumHTTPError)?.accessMayHaveChanged == true { await self?.refresh() }
        })
    }

    init(server: AlbumServer) {
        service = AlbumService(cloud: PartyPicAPI(server: server))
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
        let item = try await service.cloud.cover(album.id)
        try Task.checkCancellation()
        guard albums.contains(where: { $0.id.identifies(album.id) }) else { throw CancellationError() }
        write(item, key: "cover-" + album.id.zone)
        return item
    }

    func refresh(quiet: Bool = false) async {
        if quiet && refreshInFlight { return }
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
            if !hasLoadedList { print("PartyPic: initial album list received, count=\(result.count)") }
            #endif
            hasLoadedList = true
            listError = nil
            for (zone, job) in jobs {
                let access = result.first { $0.id.zone == zone }?.mediaAccess
                if access?.canUpload != true, !job.uploads.remaining.isEmpty { job.uploads.discard() }
                if access?.canDownload != true, job.saves.selecting || job.saves.status != nil { job.saves.revokeAccess() }
            }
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
                let item = try await service.cloud.call(PartyPicAPI.MediaDTO.self, zone + "/items/" + id).item()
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
                    message = "相册已创建，无需重复创建。\n" + warnings.joined(separator: "\n") + "\n可在相册管理中调整。"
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
