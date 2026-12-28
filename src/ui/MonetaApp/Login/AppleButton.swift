import AuthenticationServices
import Moneta
import SwiftUI

struct AppleButton: View {
    static let height: CGFloat = 44

    let done: (Result<AppleCredential, any Error>) -> Void
    @State private var verifier = ""

    var body: some View {
        SignInWithAppleButton(.continue) { request in
            verifier = Backend.makeVerifier()
            request.nonce = Backend.challenge(for: verifier)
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
    private static let userKey = "appleUser"

    static var user: String? {
        get { UserDefaults.standard.string(forKey: userKey) }
        set { UserDefaults.standard.set(newValue, forKey: userKey) }
    }

    private let user: String
    private let code: String
    private let verifier: String

    init(_ authorization: ASAuthorization, verifier: String) throws {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential, let code = credential.authorizationCode else {
            throw ASAuthorizationError(.invalidResponse)
        }
        user = credential.user
        self.code = String(decoding: code, as: UTF8.self)
        self.verifier = verifier
    }

    func signIn() async throws {
        try await moneta.backend.signIn(withAppleCode: code, verifier: verifier)
        Self.user = user
    }

    static func signOutIfRevoked() async {
        guard let user, (try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: user)) == .revoked else { return }
        try? await moneta.backend.signOut()
    }
}
