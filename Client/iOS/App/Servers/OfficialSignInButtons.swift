import AuthenticationServices
import CryptoKit
import GoogleSignIn
import SwiftUI

struct OfficialSignInButtons: View {
    let service: AlbumAccountService
    @Binding var busy: Bool
    let authenticated: (String) async throws -> Void
    let failed: (Error) -> Void
    @State private var nonce = ""
    @State private var task: Task<Void, Never>?

    var body: some View {
        SignInWithAppleButton(.signIn) { request in
            let raw = UUID().uuidString
            nonce = SHA256.hash(data: Data(raw.utf8)).hex
            request.nonce = nonce
            request.requestedScopes = [.email]
        } onCompletion: { result in
            run {
                let auth = try result.get()
                guard !nonce.isEmpty, let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                      let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
                    throw URLError(.cannotParseResponse)
                }
                return try await service.federatedLogin("apple", token: token, nonce: nonce)
            }
        }
        .frame(height: 46).disabled(busy)
        Button("使用 Google 登录") {
            run {
                let client = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String ?? ""
                guard client.first?.isNumber == true else {
                    throw AlbumHTTPError(status: 503, errorDescription: "此版本尚未配置 Google 登录")
                }
                let root = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .first { $0.activationState == .foregroundActive }?.keyWindow?.rootViewController
                guard var presenter = root else { throw URLError(.cannotLoadFromNetwork) }
                while let next = presenter.presentedViewController { presenter = next }
                let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
                guard let token = result.user.idToken?.tokenString else { throw URLError(.cannotParseResponse) }
                return try await service.federatedLogin("google", token: token)
            }
        }.disabled(busy)
        .onDisappear { task?.cancel() }
    }

    private func run(_ login: @escaping @MainActor () async throws -> String) {
        guard !busy else { return }
        busy = true
        task = Task { @MainActor in
            defer { busy = false }
            do {
                let token = try await login()
                try Task.checkCancellation()
                try await authenticated(token)
            } catch { if !Task.isCancelled { failed(error) } }
        }
    }
}
