import Foundation

// Standalone host test. DeviceCheck replies and the HTTP transport are confined to this process.
final class DCAppAttestService {
    static let shared = DCAppAttestService()
    let isSupported = true
    private(set) var generated = 0
    func generateKey() async throws -> String {
        generated += 1
        return Data(repeating: UInt8(generated), count: 32).base64EncodedString()
    }
    func attestKey(_ id: String, clientDataHash: Data) async throws -> Data { clientDataHash }
    func generateAssertion(_ id: String, clientDataHash: Data) async throws -> Data { clientDataHash }
}

struct AlbumServer {
    static let hosted = Self()
    let api = URL(string: "https://fixture.invalid/friend-albums")!
}

struct TwelveAPI {
    static func request(_ url: URL, token: String, method: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        return request
    }
}

enum AlbumHTTP {
    static let session = Transport()
    final class Transport {
        var reject = true
        var loseReply = false
        var confirmed = false
        var confirmations = 0
        var registers = 0
        var redemptions = 0
        var rejectAssertion = false
        var canRestart = false
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url!
            var status = 200
            let body: [String: Any]
            switch url.lastPathComponent {
            case "challenge":
                body = ["member": VerifyAdmissionRegistration.member, "instance": "fixture",
                        "challenge": String(repeating: "a", count: 64), "expires": Date.now.timeIntervalSince1970 * 1000 + 60_000]
            case "restart":
                body = ["canRestart": canRestart]
            case "register":
                registers += 1
                if loseReply { throw URLError(.networkConnectionLost) }
                status = reject ? 403 : 200
                body = reject ? ["code": "ATTESTATION_REJECTED"] : ["registered": true]
            case "confirm":
                confirmations += 1
                status = confirmed ? 200 : 404
                body = ["registered": confirmed]
            case "v2":
                redemptions += 1
                status = rejectAssertion ? 404 : 200
                body = ["admitted": !rejectAssertion]
            default: preconditionFailure()
            }
            let bytes = try JSONSerialization.data(withJSONObject: body)
            return (bytes, HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
    }
}

@main
enum VerifyAdmissionRegistration {
    static let credential = String(repeating: "ab", count: 32)
    static let member = AppAttestWire.shaHex(Data(credential.utf8))

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = OfficialAppAttest(stateDirectory: root)
        let file = root.appending(path: member)
        func expireChallenge() throws {
            var state = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
            var pending = state["pending"] as! [String: Any]
            var challenge = pending["challenge"] as! [String: Any]
            challenge["expires"] = 0
            pending["challenge"] = challenge
            state["pending"] = pending
            try JSONSerialization.data(withJSONObject: state).write(to: file)
        }
        let server = AlbumHTTP.session
        do {
            try await client.verifyDevice(credential: credential, code: "2AC7Z")
            preconditionFailure()
        } catch OfficialAppAttest.Problem.rejected {}
        precondition(server.confirmations == 0 && server.redemptions == 0 && server.registers == 1)
        try expireChallenge()
        server.reject = false
        server.loseReply = true
        do {
            try await client.verifyDevice(credential: credential)
            preconditionFailure()
        } catch OfficialAppAttest.Problem.unconfirmed {}
        precondition(server.confirmations == 1 && DCAppAttestService.shared.generated == 2)
        try expireChallenge()
        do {
            try await client.verifyDevice(credential: credential)
            preconditionFailure()
        } catch OfficialAppAttest.Problem.recovery {}
        precondition(server.confirmations == 2 && DCAppAttestService.shared.generated == 2)
        server.confirmed = true
        try await client.verifyDevice(credential: credential, code: "2AC7Z")
        precondition(server.confirmations == 3 && server.registers == 2 && server.redemptions == 1)
        server.rejectAssertion = true
        do {
            try await client.verifyDevice(credential: credential, code: "2AC7Z")
            preconditionFailure()
        } catch OfficialAppAttest.Problem.assertionUnconfirmed {}
        precondition(DCAppAttestService.shared.generated == 2)
        server.rejectAssertion = false
        server.loseReply = false
        server.canRestart = true
        try Data("invalid local state".utf8).write(to: file)
        try await client.verifyDevice(credential: credential, code: "2AC7Z")
        precondition(DCAppAttestService.shared.generated == 3 && server.redemptions == 3)
        print("Verified rejected registration, expired nonce, lost reply confirmation, recovery and redemption.")
    }
}
