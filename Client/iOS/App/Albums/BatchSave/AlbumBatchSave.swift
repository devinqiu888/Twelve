import Foundation
import Combine

@MainActor
final class AlbumBatchSave: ObservableObject {
    struct Status {
        let total: Int
        var saved = 0
        var failed = 0
        var item: AlbumItem?
        var fraction = 0.0
        var waiting = false
        var writing = false
        var stopping = false
    }

    @Published private(set) var selecting = false
    @Published private(set) var selection: Set<String> = []
    @Published private(set) var status: Status?
    @Published private(set) var lastSavedID: String?
    @Published var notice: String?
    private var work: Task<Void, Never>?
    private var currentDownload: UUID?
    private var invalidated: Set<String> = []

    func setSelecting(_ enabled: Bool) {
        guard work == nil else { return }
        notice = nil
        selection = []
        selecting = enabled
    }

    func toggle(_ id: String) {
        guard work == nil else { return }
        if !selection.insert(id).inserted { selection.remove(id) }
    }

    func toggleAll(_ items: [AlbumItem]) {
        guard work == nil else { return }
        let ids = Set(items.map(\.id))
        selection = ids.isSubset(of: selection) ? [] : ids
    }

    func invalidate(_ id: String) {
        selection.remove(id)
        if lastSavedID == id { lastSavedID = nil }
        if work != nil { invalidated.insert(id) }
        if status?.item?.id == id { stop() }
    }

    func retainVisible(_ ids: [String]) { selection.formIntersection(ids) }

    func start(_ items: [AlbumItem], album: Album.ID, service: AlbumService, accessChanged: @escaping @MainActor () async -> Bool) {
        begin(items.filter { selection.contains($0.id) }, album: album, service: service, accessChanged: accessChanged)
    }

    func saveSingle(_ item: AlbumItem, album: Album.ID, service: AlbumService, accessChanged: @escaping @MainActor () async -> Bool) {
        begin([item], album: album, service: service, accessChanged: accessChanged)
    }

    private func begin(_ queue: [AlbumItem], album: Album.ID, service: AlbumService, accessChanged: @escaping @MainActor () async -> Bool) {
        guard work == nil, !queue.isEmpty else { return }
        notice = nil
        lastSavedID = nil
        status = Status(total: queue.count)
        work = Task { await run(queue, album: album, service: service, accessChanged: accessChanged) }
    }

    func stop() {
        guard let work else { return }
        status?.stopping = true
        work.cancel()
    }

    func revokeAccess() {
        stop()
        selecting = false
        selection.removeAll()
    }

    private func run(_ queue: [AlbumItem], album: Album.ID, service: AlbumService,
                     accessChanged: @MainActor () async -> Bool) async {
        defer { work = nil; status = nil; invalidated.removeAll() }
        do { try await PhotoLibraryService.authorize(.addOnly) }
        catch { notice = albumErrorMessage(error); return }

        var firstError: String?
        for item in queue {
            guard !Task.isCancelled else { break }
            guard !invalidated.contains(item.id) else { continue }
            status?.item = item
            status?.waiting = false
            status?.writing = false
            status?.fraction = 0
            // Progress messages can arrive after the download or even after a retry.
            let ticket = UUID()
            currentDownload = ticket
            do {
                let files = try await service.originals(for: item, in: album, waiting: { [weak self] waiting in
                    Task { @MainActor [weak self] in
                        guard self?.currentDownload == ticket else { return }
                        self?.status?.waiting = waiting
                    }
                }) { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.currentDownload == ticket,
                              Int(fraction * 100) > Int((self.status?.fraction ?? 0) * 100) else { return }
                        self.status?.fraction = fraction
                    }
                }
                defer { files.discard() }
                currentDownload = nil
                try Task.checkCancellation()
                status?.fraction = 1
                status?.writing = true
                try await PhotoLibraryService.save(files)
                // Once Photos commits, this item is complete even if Stop was tapped meanwhile.
                lastSavedID = item.id
                selection.remove(item.id)
                status?.fraction = 0
                status?.saved += 1
            } catch {
                currentDownload = nil
                if Task.isCancelled || error is CancellationError { break }
                status?.fraction = 0
                status?.failed += 1
                if firstError == nil { firstError = item.filename + "：" + albumErrorMessage(error) }
                if let http = error as? AlbumHTTPError {
                    if http.status == 401 { break }
                    if http.accessMayHaveChanged {
                        let canContinue = await accessChanged()
                        if !canContinue || http.code != "ALBUM_NOT_FOUND" { break }
                    }
                }
                if (error as? AlbumError) == .saveAccess { break }
            }
        }

        let saved = status?.saved ?? 0
        if saved == queue.count {
            selecting = false
            notice = L10n.text("已保存 %1$@ 项到系统照片", String(describing: saved))
        } else {
            let remaining = queue.count - saved
            notice = (Task.isCancelled ? L10n.text("已停止。") : "") + L10n.text("已保存 %1$@ 项，剩余 %2$@ 项。", String(describing: saved), String(describing: remaining))
                + (firstError.map { "\n" + $0 } ?? "")
        }
    }
}
