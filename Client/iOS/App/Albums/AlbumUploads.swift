import Combine
import Foundation

@MainActor
protocol UploadBackgroundExecution {
    func begin(expiration: @escaping @MainActor () -> Void)
    func update(completed: Int, total: Int, fraction: Double)
    func finish(success: Bool)
}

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
    private var background: UploadBackgroundExecution?

    // A retry can fail again before the view observes the running state.
    var retryID: UUID? { !running && !remaining.isEmpty ? generation : nil }
    var completed: Int { total - remaining.count }
    var overall: Double { (Double(completed) + (fraction ?? 0)) / Double(max(1, total)) }

    func enqueue(_ assets: [String]) {
        guard !running, remaining.isEmpty else { return }
        remaining = assets.map { Entry(asset: $0) }
        total = assets.count
        failure = nil
    }

    func start(_ operation: @escaping Operation, background: UploadBackgroundExecution? = nil,
               onFailure: @escaping @MainActor (Error) async -> Void) {
        guard !running, !remaining.isEmpty else { return }
        running = true
        failure = nil
        let ticket = UUID()
        generation = ticket
        self.background = background
        background?.begin { [weak self] in
            guard let self, self.generation == ticket else { return }
            self.stop()
        }
        background?.update(completed: completed, total: total, fraction: 0)
        work = Task { [self] in
            defer {
                if generation == ticket { finish() }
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
                                self.background?.update(completed: self.completed, total: self.total, fraction: next)
                            }
                        }
                    }
                    try Task.checkCancellation()
                    guard generation == ticket else { return }
                    remaining.removeFirst()
                    revision += 1
                    background?.update(completed: completed, total: total, fraction: 0)
                } catch {
                    guard generation == ticket, !Task.isCancelled else { return }
                    failure = error.localizedDescription
                    await onFailure(error)
                    return
                }
            }
        }
    }

    func stop() {
        guard running else { return }
        invalidate()
    }

    private func invalidate() {
        generation = UUID()
        work?.cancel()
        finish()
    }

    private func finish() {
        background?.finish(success: remaining.isEmpty)
        background = nil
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

#if os(iOS)
import BackgroundTasks
import UIKit

@MainActor
final class AlbumUploadBackground: UploadBackgroundExecution {
    private var shortTask: UIBackgroundTaskIdentifier = .invalid
    private var task: BGTask?
    private var expiration: (@MainActor () -> Void)?
    private var units: Int64 = 0
    private var totalUnits: Int64 = 0
    private var subtitle = L10n.text("正在准备上传")
    private let title = L10n.text("正在上传")

    func begin(expiration: @escaping @MainActor () -> Void) {
        self.expiration = expiration
        // Cover startup as well as devices where continued processing is unavailable.
        shortTask = UIApplication.shared.beginBackgroundTask(withName: "Album upload") { [weak self] in
            guard let self, self.shortTask != .invalid else { return }
            self.expiration?()
        }
        guard #available(iOS 26.0, *), let bundle = Bundle.main.bundleIdentifier else { return }
        let id = bundle + ".upload." + UUID().uuidString
        let scheduler = BGTaskScheduler.shared
        guard scheduler.register(forTaskWithIdentifier: id, using: .main, launchHandler: { [weak self] task in
            guard let self, self.expiration != nil, let upload = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.task = upload
            upload.expirationHandler = { [weak self] in
                Task { @MainActor in self?.expiration?() }
            }
            self.report(to: upload)
            self.endShortTask()
        }) else { return }

        let request = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: subtitle)
        // A delayed job must never restart a stopped batch. The foreground queue runs only once.
        request.strategy = .fail
        Task.detached {
            if #available(iOS 27.0, *) {
                try? await scheduler.submitTaskRequest(request)
            } else {
                try? scheduler.submit(request)
            }
        }
    }

    func update(completed: Int, total: Int, fraction: Double) {
        totalUnits = Int64(total) * 100
        // Reserve the last percent of each item for the server's completion response.
        units = Int64(completed) * 100 + min(99, Int64(fraction * 100))
        subtitle = L10n.text("已上传 %1$@/%2$@", String(completed), String(total))
        if #available(iOS 26.0, *), let upload = task as? BGContinuedProcessingTask {
            report(to: upload)
        }
    }

    @available(iOS 26.0, *)
    private func report(to upload: BGContinuedProcessingTask) {
        upload.progress.totalUnitCount = totalUnits
        upload.progress.completedUnitCount = units
        if upload.subtitle != subtitle { upload.updateTitle(title, subtitle: subtitle) }
    }

    func finish(success: Bool) {
        expiration = nil
        task?.expirationHandler = nil
        task?.setTaskCompleted(success: success)
        task = nil
        endShortTask()
    }

    private func endShortTask() {
        guard shortTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(shortTask)
        shortTask = .invalid
    }
}
#endif
