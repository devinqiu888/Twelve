import Foundation

private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var entries = [Bool]()
    func add(_ value: Bool) { lock.withLock { entries.append(value) } }
    var values: [Bool] { lock.withLock { entries } }
}

@main
struct VerifyDownloadQueue {
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func reply(_ status: Int, _ text: String, retry: String = "2") throws -> (URL, URLResponse) {
            let url = folder.appendingPathComponent(UUID().uuidString)
            try Data(text.utf8).write(to: url)
            return (url, HTTPURLResponse(url: URL(string: "https://album.example/files/original")!,
                                         statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Retry-After": retry])!)
        }
        func request() -> URLRequest { URLRequest(url: URL(string: "https://albums.example/original")!) }
        let busy = #"{"code":"DOWNLOAD_BUSY","error":"等待名额"}"#
        let events = Events()
        let queue = AlbumDownloadQueue(changed: { events.add($0) })
        var attempts = 0
        let (file, _) = try await queue.fetch(request: request, attempt: { _ in
            attempts += 1
            if attempts < 3 { return try reply(429, busy, retry: "3") }
            queue.setWaiting(false)
            return try reply(200, "original data")
        }, pause: { seconds in precondition((3...3.5).contains(seconds)) })
        let data = try Data(contentsOf: file)
        precondition(data == Data("original data".utf8))
        precondition(events.values == [true, false] && attempts == 3)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        precondition(files.count == 1)

        for code: URLError.Code in [.networkConnectionLost, .timedOut] {
            var requests = 0
            var transfers = 0
            let (retried, _) = try await queue.fetch(request: {
                requests += 1
                return request()
            }, attempt: { _ in
                transfers += 1
                if transfers == 1 { throw URLError(code) }
                return try reply(200, "complete original")
            })
            let original = try Data(contentsOf: retried)
            precondition(requests == 1 && transfers == 2 && original == Data("complete original".utf8))
        }

        for (code, expectedAttempts): (URLError.Code, Int) in [(.networkConnectionLost, 2), (.cancelled, 1), (.secureConnectionFailed, 1)] {
            var attempts = 0
            do {
                _ = try await queue.fetch(request: request, attempt: { _ in
                    attempts += 1
                    throw URLError(code)
                })
                preconditionFailure("terminal download error must propagate")
            } catch let error as URLError {
                precondition(error.code == code && attempts == expectedAttempts)
            }
        }

        let nonQueue = try await queue.fetch(request: request, attempt: { _ in try reply(429, #"{"code":"OTHER_LIMIT"}"#) },
                                              pause: { _ in preconditionFailure("unrelated errors cannot be queued") })
        precondition((nonQueue.1 as? HTTPURLResponse)?.statusCode == 429)

        let expired = #"{"code":"TRANSFER_UNAUTHORIZED"}"#
        var issued = 0
        func ticket() -> URLRequest {
            issued += 1
            var next = request()
            next.setValue("Bearer ticket-\(issued)", forHTTPHeaderField: "Authorization")
            return next
        }

        var calls = 0
        let recovered = try await queue.fetch(request: ticket, attempt: { next in
            calls += 1
            let bearer = next.value(forHTTPHeaderField: "Authorization")
            switch calls {
            case 1:
                precondition(bearer == "Bearer ticket-1")
                return try reply(429, busy)
            case 2:
                precondition(bearer == "Bearer ticket-1")
                return try reply(401, expired)
            default:
                precondition(bearer == "Bearer ticket-2")
                return try reply(200, "original")
            }
        }, pause: { _ in })
        precondition(issued == 2 && calls == 3)
        let recoveredBytes = try Data(contentsOf: recovered.0)
        precondition(recoveredBytes == Data("original".utf8))

        for (status, code, count) in [(401, "TRANSFER_UNAUTHORIZED", 2), (401, "DEVICE_REQUIRED", 1),
                                       (403, "MEMBERSHIP_CHANGED", 1), (403, "MEDIA_PERMISSION", 1)] {
            issued = 0
            let terminal = try await queue.fetch(request: ticket, attempt: { _ in
                try reply(status, "{\"code\":\"" + code + "\"}")
            })
            precondition(issued == count && (terminal.1 as? HTTPURLResponse)?.statusCode == status)
            precondition(!AlbumDownloadQueue.errorBody(at: terminal.0).isEmpty)
        }

        issued = 0
        do {
            _ = try await queue.fetch(request: {
                if issued > 0 { throw URLError(.userAuthenticationRequired) }
                return ticket()
            }, attempt: { _ in try reply(401, expired) })
            preconditionFailure("failed reauthorization must stop the download")
        } catch let error as URLError { precondition(error.code == .userAuthenticationRequired) }

        let waiting = Events()
        let cancellable = AlbumDownloadQueue(changed: { waiting.add($0) })
        let task = Task { try await cancellable.fetch(request: request, attempt: { _ in try reply(429, busy) }) }
        for _ in 0..<100 where waiting.values.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        precondition(waiting.values == [true])
        task.cancel()
        do { _ = try await task.value; preconditionFailure("queue continued after cancellation") }
        catch is CancellationError {}
        precondition(waiting.values == [true, false])
        print("Verified transfer ticket renewal, account and role failures, queue waits, cancellation and temporary file cleanup.")
    }
}
