import Foundation

/// One state per component. URLSession may report progress from a delegate queue.
final class AlbumDownloadQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting = false
    private let changed: (@Sendable (Bool) -> Void)?

    init(changed: (@Sendable (Bool) -> Void)?) { self.changed = changed }

    func setWaiting(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard waiting != value else { return }
        waiting = value
        changed?(value)
    }

    static func errorBody(at file: URL) -> Data {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 8192 else { return Data() }
        return (try? Data(contentsOf: file)) ?? Data()
    }

    func fetch(request: () async throws -> URLRequest,
               attempt: (URLRequest) async throws -> (URL, URLResponse),
               pause: (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async throws -> (URL, URLResponse) {
        defer { setWaiting(false) }
        try Task.checkCancellation()
        var current = try await request()
        var renewed = false
        var retriedNetworkFailure = false
        while true {
            try Task.checkCancellation()
            let file: URL
            let response: URLResponse
            do {
                (file, response) = try await attempt(current)
            } catch let error as URLError where !retriedNetworkFailure &&
                (error.code == .networkConnectionLost || error.code == .timedOut) {
                try Task.checkCancellation()
                retriedNetworkFailure = true
                continue
            }
            guard let http = response as? HTTPURLResponse, [401, 429].contains(http.statusCode),
                  let error = try? JSONDecoder().decode([String: String].self, from: Self.errorBody(at: file)) else {
                return (file, response)
            }
            if http.statusCode == 401, error["code"] == "TRANSFER_UNAUTHORIZED", !renewed {
                try? FileManager.default.removeItem(at: file)
                try Task.checkCancellation()
                current = try await request()
                renewed = true
                continue
            }
            guard http.statusCode == 429, error["code"] == "DOWNLOAD_BUSY" else { return (file, response) }
            // The file service accepted this ticket and only deferred the transfer.
            renewed = false
            try? FileManager.default.removeItem(at: file)
            setWaiting(true)
            let seconds = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 2
            try await pause(Double(max(1, min(30, seconds))) + Double.random(in: 0...0.5))
        }
    }
}
