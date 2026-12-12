import DeviceCheck
import Foundation

actor OfficialAppAttest {
    static let shared = OfficialAppAttest()

    enum Problem: String, LocalizedError {
        case unsupported = "此设备无法使用 Apple App Attest 完成官方准入。"
        case systemUpdate = "首次注册官方设备需要 iOS 27 或更高版本，请更新系统后重试。"
        case rejected = "官方服务拒绝了此设备的注册证明。请核对 TestFlight 构建和系统版本，再联系签发方恢复设备验证。"
        case unavailable = "官方设备验证暂不可用，请稍后重试。"
        case recovery = "此设备的验证绑定需要恢复，请联系邀请码签发方。"
        case assertionUnconfirmed = "本次设备验证未通过，请重试。若多次失败，请联系签发方核对设备绑定。"
        case unconfirmed = "暂时无法确认注册结果，请重试或联系签发方。"
        case invalidCode = "官方设备邀请码无效、已过期或已使用。"
        case slowDown = "操作过于频繁，请稍后重试。"
        var errorDescription: String? { L10n.text(rawValue) }
    }

    private enum Purpose: String { case register, redeem, confirm }

    private struct PendingRegistration: Codable {
        let challenge: AppAttestWire.Challenge
        var proof: Data?
        var submissionUnconfirmed = false
    }

    private struct Key: Codable {
        let appleID: String
        var instance: String?
        var pending: PendingRegistration?

        var wireID: String {
            get throws {
                guard let bytes = Data(base64Encoded: appleID), bytes.count == 32 else { throw Problem.unavailable }
                return AppAttestWire.hex(bytes)
            }
        }
    }

    private struct RestartReply: Decodable { let canRestart: Bool }
    private struct RegistrationReply: Decodable { let registered: Bool }
    private struct RedemptionReply: Decodable { let admitted: Bool }
    private enum Status: Error { case code(Int, String?) }

    private let service = DCAppAttestService.shared
    private let route = AlbumServer.hosted.api.appending(path: "admission/v2")
    private var busy = false
    private let stateDirectory: URL?

    init(stateDirectory: URL? = nil) { self.stateDirectory = stateDirectory }

    /// With no code, register so the administrator can issue a code for this member.
    func verifyDevice(credential: String, code: String? = nil) async throws {
        guard service.isSupported else { throw Problem.unsupported }
        guard !busy else { throw Problem.slowDown }
        busy = true
        defer { busy = false }
        do {
            do {
                try await run(credential: credential, code: code)
            } catch let problem as Problem where problem == .recovery || problem == .assertionUnconfirmed {
                let data = try await post(route.appending(path: "register/restart"), credential: credential,
                                          body: AppAttestWire.confirmationBody)
                guard try JSONDecoder().decode(RestartReply.self, from: data).canRestart else { throw problem }
                // The server atomically confirmed no binding and invalidated outstanding registration challenges.
                let file = try stateFile(member: AppAttestWire.shaHex(Data(credential.utf8)))
                try save(Key(appleID: try await service.generateKey()), to: file)
                try await run(credential: credential, code: code)
            }
        } catch let problem as Problem {
            throw problem
        } catch Status.code(429, _) {
            throw Problem.slowDown
        } catch {
            try Task.checkCancellation()
            throw Problem.unavailable
        }
    }

    func replaceRevokedKey(credential: String) async throws {
        guard service.isSupported else { throw Problem.unsupported }
        guard !busy else { throw Problem.slowDown }
        busy = true
        defer { busy = false }
        let file = try stateFile(member: AppAttestWire.shaHex(Data(credential.utf8)))
        let replacement = Key(appleID: try await service.generateKey())
        try save(replacement, to: file)
    }

    private func run(credential: String, code: String?) async throws {
        let member = AppAttestWire.shaHex(Data(credential.utf8))
        let file = try stateFile(member: member)
        var key: Key
        do {
            key = try JSONDecoder().decode(Key.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            key = Key(appleID: try await service.generateKey())
            try save(key, to: file)
        } catch is DecodingError {
            throw Problem.recovery
        }
        try await registerIfNeeded(&key, file: file, credential: credential, member: member)
        guard let code, let instance = key.instance else { return }

        let body = try JSONEncoder().encode(["code": code])
        do {
            let data = try await submitAssertion(.redeem, at: route, key: key, instance: instance,
                                                 credential: credential, member: member, body: body)
            guard try JSONDecoder().decode(RedemptionReply.self, from: data).admitted else { throw Problem.unavailable }
        } catch Status.code(403, "ADMISSION_REQUIRED") {
            throw Problem.invalidCode
        } catch Status.code(404, _) {
            throw Problem.assertionUnconfirmed
        }
    }

    private func registerIfNeeded(_ key: inout Key, file: URL,
                                  credential: String, member: String) async throws {
        if key.instance != nil { return }
        #if os(iOS)
        guard #available(iOS 27, *) else { throw Problem.systemUpdate }
        #endif
        if let pending = key.pending, !pending.challenge.isLive, !pending.submissionUnconfirmed {
            // No registration could have committed. An attestation for the expired nonce cannot be reused.
            key = Key(appleID: try await service.generateKey())
            try save(key, to: file)
        }
        let keyID = try key.wireID
        var pending: PendingRegistration
        if let saved = key.pending {
            pending = saved
        } else {
            let challenge = try await challenge(.register, keyID: keyID, credential: credential, member: member)
            pending = PendingRegistration(challenge: challenge)
            key.pending = pending
            try save(key, to: file)
        }

        let instance = pending.challenge.instance
        if pending.submissionUnconfirmed {
            do {
                try await confirm(key, instance: instance, credential: credential, member: member)
                try saveRegistration(&key, instance: instance, file: file)
                return
            } catch Problem.unconfirmed {
                // A negative confirmation cannot prove the key was revoked. Leave replacement to the user.
                guard pending.challenge.isLive, pending.proof != nil else { throw Problem.recovery }
                // If the first request never arrived, submit the still-valid proof again.
            }
        }
        guard pending.challenge.isLive else { throw Problem.recovery }
        if pending.proof == nil {
            let hash = try AppAttestWire.clientDataHash(pending.challenge, purpose: Purpose.register.rawValue, keyID: keyID)
            do {
                pending.proof = try await service.attestKey(key.appleID, clientDataHash: hash)
            } catch DCError.serverUnavailable {
                // Apple requires the same key and hash on the next attempt.
                throw Problem.unavailable
            } catch DCError.featureUnsupported {
                throw Problem.unsupported
            } catch DCError.invalidKey {
                throw Problem.recovery
            }
        }
        guard let proof = pending.proof, pending.challenge.isLive else { throw Problem.unavailable }
        let previouslyUnconfirmed = pending.submissionUnconfirmed
        pending.submissionUnconfirmed = true
        key.pending = pending
        try save(key, to: file)
        let body = try JSONEncoder().encode([
            "keyID": keyID, "challenge": pending.challenge.challenge, "object": AppAttestWire.base64URL(proof)
        ])
        do {
            let reply = try await post(route.appending(path: "register"), credential: credential, body: body)
            guard try JSONDecoder().decode(RegistrationReply.self, from: reply).registered else { throw Problem.unconfirmed }
        } catch Status.code(403, "ATTESTATION_REJECTED") {
            // A first rejection is definitive. Preserve uncertainty from an earlier lost reply.
            pending.submissionUnconfirmed = previouslyUnconfirmed
            key.pending = pending
            try save(key, to: file)
            throw Problem.rejected
        } catch Status.code(429, _) {
            throw Problem.slowDown
        } catch {
            try Task.checkCancellation()
            try await confirm(key, instance: instance, credential: credential, member: member)
        }
        try saveRegistration(&key, instance: instance, file: file)
    }

    private func saveRegistration(_ key: inout Key, instance: String, file: URL) throws {
        key.instance = instance
        key.pending = nil
        try save(key, to: file)
    }

    private func confirm(_ key: Key, instance: String, credential: String, member: String) async throws {
        do {
            let data = try await submitAssertion(.confirm, at: route.appending(path: "register/confirm"),
                                                 key: key, instance: instance, credential: credential,
                                                 member: member, body: AppAttestWire.confirmationBody)
            guard try JSONDecoder().decode(RegistrationReply.self, from: data).registered else { throw Problem.unconfirmed }
        } catch Status.code(404, _) {
            throw Problem.unconfirmed
        }
    }

    private func submitAssertion(_ purpose: Purpose, at url: URL, key: Key, instance: String,
                                 credential: String, member: String, body: Data) async throws -> Data {
        let keyID = try key.wireID
        let challenge = try await challenge(purpose, keyID: keyID, credential: credential, member: member)
        guard challenge.instance == instance else { throw Problem.recovery }
        let hash = try AppAttestWire.clientDataHash(challenge, purpose: purpose.rawValue, keyID: keyID, body: body)
        let assertion: Data
        do {
            assertion = try await service.generateAssertion(key.appleID, clientDataHash: hash)
        } catch DCError.invalidKey {
            throw Problem.recovery
        }
        guard challenge.isLive else { throw Problem.unavailable }
        return try await post(url, credential: credential, body: body, headers: [
            "Twelve-Attest-Key": keyID,
            "Twelve-Attest-Challenge": challenge.challenge,
            "Twelve-Attest-Assertion": AppAttestWire.base64URL(assertion)
        ])
    }

    private func challenge(_ purpose: Purpose, keyID: String, credential: String,
                           member: String) async throws -> AppAttestWire.Challenge {
        let body = try JSONEncoder().encode(["purpose": purpose.rawValue, "keyID": keyID])
        let data = try await post(route.appending(path: "challenge"), credential: credential, body: body)
        let result = try JSONDecoder().decode(AppAttestWire.Challenge.self, from: data)
        guard result.member == member, !result.instance.isEmpty,
              AppAttestWire.isHexDigest(result.challenge), result.isLive else { throw Problem.unavailable }
        return result
    }

    private func post(_ url: URL, credential: String, body: Data, headers: [String: String] = [:]) async throws -> Data {
        try Task.checkCancellation()
        var request = TwelveAPI.request(url, token: credential, method: "POST")
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = body
        let (data, response) = try await AlbumHTTP.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Problem.unavailable }
        guard http.statusCode == 200 else {
            struct Failure: Decodable { let code: String }
            let code = (try? JSONDecoder().decode(Failure.self, from: data))?.code
            throw Status.code(http.statusCode, code)
        }
        return data
    }

    private func stateFile(member: String) throws -> URL {
        var directory = try stateDirectory ?? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appending(path: "AppAttest")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try directory.setResourceValues(options)
        return directory.appending(path: member)
    }

    private func save(_ key: Key, to file: URL) throws {
        try JSONEncoder().encode(key).write(to: file, options: [.atomic, .completeFileProtection])
    }
}
