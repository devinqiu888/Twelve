import Foundation

struct AlbumEvent: Decodable {
    let type: String
    let album: String?
    let id: String?
    let state: String?
}

extension TwelveAPI {
    func listen(disconnected: @escaping @MainActor () -> Void,
                receive: @escaping @MainActor (AlbumEvent) async -> Void) async {
        guard var parts = URLComponents(url: server.api.appendingPathComponent("events"), resolvingAgainstBaseURL: false),
              parts.scheme == "https" else { return }
        parts.scheme = "wss"
        guard let url = parts.url else { return }
        var backoff = 1
        while !Task.isCancelled {
            do {
                let request = Self.request(url, token: try await authorization())
                let socket = AlbumHTTP.session.webSocketTask(with: request)
                socket.maximumMessageSize = 2048
                try await withTaskCancellationHandler {
                    socket.resume()
                    defer { socket.cancel(with: .goingAway, reason: nil) }
                    // Ping idle links; renew identity before the server-side subscription expires.
                    let heartbeat = Task {
                        defer { socket.cancel(with: .goingAway, reason: nil) }
                        for _ in 0..<8 {
                            try await Task.sleep(for: .seconds(30))
                            socket.sendPing { error in
                                if error != nil { socket.cancel(with: .goingAway, reason: nil) }
                            }
                        }
                    }
                    defer { heartbeat.cancel() }
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        guard case let .string(json) = message,
                              let event = try? JSONDecoder().decode(AlbumEvent.self, from: Data(json.utf8)) else { continue }
                        backoff = 1
                        await receive(event)
                    }
                } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
            } catch { /* Reconcile via HTTP and retry with a freshly scoped identity. */ }
            await disconnected()
            if Task.isCancelled { return }
            do { try await Task.sleep(for: .seconds(backoff) + .milliseconds(Int.random(in: 0...500))) } catch { return }
            backoff = min(60, backoff * 2)
        }
    }
}
