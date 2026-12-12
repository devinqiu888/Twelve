import Foundation

@main
struct VerifyAlbumSync {
    @MainActor static func main() async throws {
        let first = UUID(), second = UUID()
        func name(_ id: UUID) -> String { AlbumFilename.make(id, source: "IMG_0001.JPG", uti: "public.jpeg") }
        precondition(name(first) != name(second))
        precondition(name(first) == "PartyPic-" + first.uuidString.lowercased() + ".jpg")
        precondition(AlbumFilename.make(first, source: "Movie", uti: "com.apple.quicktime-movie", paired: true).hasSuffix("-motion.mov"))
        precondition(AlbumForegroundSync.cancelled(CancellationError()))
        precondition(AlbumForegroundSync.cancelled(URLError(.cancelled)))
        precondition(!AlbumForegroundSync.cancelled(URLError(.notConnectedToInternet)))
        var passes: [Bool] = []
        let sync = Task {
            await AlbumForegroundSync.run(every: .milliseconds(1)) { first in
                passes.append(first)
                if passes.count == 3 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await sync.value
        precondition(passes == [true, false, false])
        print("Verified repeated foreground refresh, cancellation, and stable distinct media names.")
    }
}
