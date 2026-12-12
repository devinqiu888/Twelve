import Foundation

enum AlbumForegroundSync {
    static func cancelled(_ error: Error) -> Bool {
        if Task.isCancelled || error is CancellationError { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    @MainActor
    static func run(every interval: Duration = .seconds(3), update: (Bool) async -> Void) async {
        var first = true
        while !Task.isCancelled {
            await update(first)
            first = false
            do { try await Task.sleep(for: interval) } catch { return }
        }
    }
}
