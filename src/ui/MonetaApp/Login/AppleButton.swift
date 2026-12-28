import AuthenticationServices
import Moneta
import SwiftUI

struct AppleButton: View {
    static let height: CGFloat = 44

    let done: (Result<AppleCredential, any Error>) -> Void
    @State private var verifier = ""

    var body: some View {
        SignInWithAppleButton(.continue) { request in
            let fresh = Backend.makeVerifier()
            verifier = fresh
            request.nonce = Backend.challenge(for: fresh)
        } onCompletion: { result in
            done(Result { try AppleCredential(result.get(), verifier: verifier) })
        }
        .signInWithAppleButtonStyle(.white)
        .frame(height: Self.height)
        .clipShape(.capsule)
        .hotReload()
    }
}

struct AppleCredential: Sendable {
    private let code: String
    private let verifier: String

    init(_ authorization: ASAuthorization, verifier: String) throws {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential, let code = credential.authorizationCode else {
            throw ASAuthorizationError(.invalidResponse)
        }
        self.code = String(decoding: code, as: UTF8.self)
        self.verifier = verifier
    }

    func signIn() async throws {
        try await moneta.backend.signIn(withAppleCode: code, verifier: verifier)
    }

    static func signOutIfRevoked() async {
        guard let user = await moneta.backend.appleUser, (try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: user)) == .revoked else { return }
        try? await moneta.backend.signOut()
    }
}
