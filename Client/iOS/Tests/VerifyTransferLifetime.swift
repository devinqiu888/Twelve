// Standalone macOS test of the production transfer controllers; Photos and the network are test doubles.
import Combine
import Foundation

struct Album { typealias ID = String }
struct AlbumItem { let id: String; var filename: String { id } }
enum AlbumError: Error { case saveAccess }
struct AlbumHTTPError: Error { let status: Int; let code: String; let accessMayHaveChanged: Bool }
func albumErrorMessage(_ error: Error) -> String { error.localizedDescription }
struct Files { let id: String; func discard() {} }
enum Access { case addOnly }
@MainActor enum PhotoLibraryService {
    static var saved: [String] = []
    static func authorize(_ access: Access) async throws {}
    static func save(_ files: Files) async throws { saved.append(files.id) }
}
@MainActor final class Gate {
    var next: CheckedContinuation<Void, Never>?
    func wait() async { await withCheckedContinuation { next = $0 } }
    func resume() { let gate = next; next = nil; gate?.resume() }
}
struct AlbumService {
    let gate: Gate
    func originals(for item: AlbumItem, in album: Album.ID, waiting: @Sendable (Bool) -> Void,
                   progress: @Sendable (Double) -> Void) async throws -> Files {
        await gate.wait()
        return Files(id: item.id)
    }
}

@MainActor
final class TestBackgroundExecution: UploadBackgroundExecution {
    var expire: (@MainActor () -> Void)?
    var progress: [Double] = []
    var results: [Bool] = []

    func begin(expiration: @escaping @MainActor () -> Void) { expire = expiration }
    func update(completed: Int, total: Int, fraction: Double) {
        progress.append((Double(completed) + fraction) / Double(total))
    }
    func finish(success: Bool) { results.append(success) }
}

@main
@MainActor
struct VerifyTransferLifetime {
    static func until(_ test: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(3)
        while !test() {
            precondition(ContinuousClock.now < end, "Timed out")
            try await Task.sleep(for: .milliseconds(1))
        }
    }
    static func verifyBackgroundUpload() async throws {
        let uploads = AlbumUploads(), gate = Gate()
        let first = TestBackgroundExecution(), retry = TestBackgroundExecution()
        uploads.enqueue(["first", "second"])
        let second = uploads.remaining[1].id
        uploads.start({ entry, progress in
            if entry.id == second {
                progress(0.5)
                await gate.wait()
            }
        }, background: first, onFailure: { _ in preconditionFailure() })
        try await until { gate.next != nil && first.progress.last == 0.75 }
        first.expire?()
        precondition(!uploads.running && uploads.retryID != nil && uploads.remaining.map(\.id) == [second])
        precondition(first.results == [false])
        uploads.start({ entry, _ in precondition(entry.id == second) },
                      background: retry, onFailure: { _ in preconditionFailure() })
        first.expire?()
        gate.resume()
        try await until { !uploads.running }
        precondition(first.results == [false] && retry.results == [true])
        precondition(retry.progress == [0.5, 1] && uploads.completed == 2)
        print("Verified background progress, expiration, retry and late cancellation isolation.")
    }

    static func main() async throws {
        try await verifyBackgroundUpload()
        let uploads = AlbumUploads(), gate = Gate()
        var screen: AlbumUploads? = uploads
        screen!.enqueue(["a", "b"])
        var attempted: [UUID] = []
        screen!.start({ entry, progress in
            attempted.append(entry.id)
            if entry.asset == "b" { throw URLError(.timedOut) }
            progress(0.5)
            await gate.wait()
        }, onFailure: { _ in })
        try await until { gate.next != nil && uploads.fraction == 0.5 }
        screen = nil
        gate.resume()
        try await until { !uploads.running }
        screen = uploads
        precondition(screen!.completed == 1 && screen!.remaining.count == 1 && screen!.failure != nil)
        let remainingID = screen!.remaining[0].id
        let firstRetry = uploads.retryID
        precondition(firstRetry != nil)
        uploads.start({ _, _ in throw URLError(.timedOut) }, onFailure: { _ in })
        try await until { !uploads.running }
        precondition(uploads.retryID != nil && uploads.retryID != firstRetry)
        screen!.start({ entry, _ in attempted.append(entry.id) }, onFailure: { _ in })
        precondition(uploads.retryID == nil && uploads.failure == nil && uploads.remaining.first?.id == remainingID)
        try await until { !uploads.running }
        precondition(uploads.retryID == nil)
        precondition(attempted.count == 3 && attempted[1] == attempted[2] && uploads.completed == 2)
        screen!.enqueue(["revoked"])
        screen!.start({ _, progress in await gate.wait(); progress(1) }, onFailure: { _ in })
        try await until { gate.next != nil }
        uploads.discard()
        uploads.enqueue(["new"])
        uploads.start({ _, _ in }, onFailure: { _ in })
        gate.resume()
        try await until { !uploads.running }
        precondition(uploads.completed == 1 && uploads.fraction == nil && uploads.revision == 3)

        let saves = AlbumBatchSave(), service = AlbumService(gate: gate)
        var albumScreen: AlbumBatchSave? = saves
        let a = AlbumItem(id: "a"), b = AlbumItem(id: "b")
        saves.setSelecting(true)
        saves.toggleAll([a, b])
        albumScreen!.start([a, b], album: "album", service: service) { true }
        try await until { gate.next != nil }
        albumScreen = nil
        gate.resume()
        try await until { PhotoLibraryService.saved == ["a"] && gate.next != nil }
        albumScreen = saves
        precondition(albumScreen!.status?.saved == 1)
        gate.resume()
        try await until { saves.status == nil }
        albumScreen!.saveSingle(a, album: "album", service: service) { true }
        albumScreen = nil
        try await until { gate.next != nil }
        gate.resume()
        try await until { saves.status == nil }
        precondition(PhotoLibraryService.saved == ["a", "b", "a"])
        saves.saveSingle(b, album: "album", service: service) { true }
        try await until { gate.next != nil }
        saves.revokeAccess()
        gate.resume()
        try await until { saves.status == nil }
        precondition(PhotoLibraryService.saved == ["a", "b", "a"])
        let uploadGate = Gate()
        for stopUpload in [true, false] {
            let startingCount = PhotoLibraryService.saved.count
            uploads.discard()
            uploads.enqueue(["concurrent"])
            uploads.start({ _, progress in progress(0.4); await uploadGate.wait() }, onFailure: { _ in })
            saves.saveSingle(b, album: "album", service: service) { true }
            try await until { gate.next != nil && uploadGate.next != nil && uploads.fraction == 0.4 }
            if stopUpload { uploads.stop() } else { saves.stop() }
            gate.resume()
            uploadGate.resume()
            try await until { saves.status == nil && !uploads.running }
            precondition(uploads.completed == (stopUpload ? 0 : 1))
            precondition((uploads.retryID != nil) == stopUpload && uploads.failure == nil)
            if stopUpload {
                uploads.discard()
                precondition(uploads.retryID == nil && uploads.remaining.isEmpty)
            }
            precondition(PhotoLibraryService.saved.count == startingCount + (stopUpload ? 1 : 0))
        }
        print("Verified concurrent transfer progress and independent stop in both directions.")
        print("Verified upload progress, stable retry IDs, cancellation isolation, and batch/single saves without a screen.")
    }
}
