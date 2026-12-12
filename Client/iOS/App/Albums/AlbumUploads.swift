import Combine
import Foundation

@MainActor
final class AlbumUploads: ObservableObject {
    struct Entry {
        let asset: String
        let id = UUID()
    }
    typealias Progress = @Sendable (Double) -> Void
    typealias Operation = @MainActor (Entry, @escaping Progress) async throws -> Void

    @Published private(set) var remaining: [Entry] = []
    @Published private(set) var total = 0
    @Published private(set) var running = false
    @Published private(set) var fraction: Double?
    @Published private(set) var failure: String?
    @Published private(set) var revision = 0
    private var work: Task<Void, Never>?
    private var generation = UUID()

    var completed: Int { total - remaining.count }
    var overall: Double { (Double(completed) + (fraction ?? 0)) / Double(max(1, total)) }

    func enqueue(_ assets: [String]) {
        guard !running, remaining.isEmpty else { return }
        remaining = assets.map { Entry(asset: $0) }
        total = assets.count
        failure = nil
    }

    func start(_ operation: @escaping Operation, onFailure: @escaping @MainActor (Error) async -> Void) {
        guard !running, !remaining.isEmpty else { return }
        running = true
        failure = nil
        let ticket = UUID()
        generation = ticket
        work = Task { [self] in
            defer {
                if generation == ticket { work = nil; running = false; fraction = nil }
            }
            while generation == ticket, let entry = remaining.first {
                fraction = nil
                do {
                    try Task.checkCancellation()
                    try await operation(entry) { [weak self] value in
                        Task { @MainActor in
                            guard let self, self.generation == ticket, self.running,
                                  self.remaining.first?.id == entry.id else { return }
                            let next = min(1, max(0, value))
                            if self.fraction.map({ Int($0 * 100) < Int(next * 100) }) ?? true {
                                self.fraction = next
                            }
                        }
                    }
                    try Task.checkCancellation()
                    guard generation == ticket else { return }
                    remaining.removeFirst()
                    revision += 1
                } catch {
                    guard generation == ticket, !Task.isCancelled else { return }
                    failure = error.localizedDescription
                    await onFailure(error)
                    return
                }
            }
        }
    }

    func dismissFailure() { failure = nil }

    func stop() {
        guard running else { return }
        invalidate()
    }

    private func invalidate() {
        generation = UUID()
        work?.cancel()
        work = nil
        running = false
        fraction = nil
    }

    func discard() {
        invalidate()
        remaining = []
        total = 0
        failure = nil
    }
}
