import AuthenticationServices
import Moneta
import SwiftUI

struct SignInScreen: View {
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var signingIn = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            Text("Moneta")
                .font(.allo(17, weight: 650))
                .foregroundStyle(.white.opacity(0.85))
            Text("Your calendar and\ntodos, together.")
                .font(.allo(30, weight: 750))
                .tracking(-0.3)
                .lineSpacing(-2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(.top, 10)
                .padding(.bottom, 14)
            CardBoard().zIndex(1)
            VStack(spacing: 10) {
                AppleButton { credential in
                    attempt(.apple) { try await credential.get().signIn() }
                }
                .disabled(signingIn)
                SignInButton(title: "Continue with Google", action: { signIn(with: .google) }) {
                    Text("G").font(.allo(18, weight: 800))
                }
                .disabled(signingIn)
                SignInButton(title: "Continue with Outlook", action: { signIn(with: .microsoft) }) {
                    Image(systemName: "envelope.fill").font(.system(size: 15, weight: .semibold))
                }
                .disabled(signingIn)
            }
            .padding(.horizontal, 56)
            .overlay(alignment: .bottom) {
                if let failure {
                    Text(failure)
                        .font(.allo(13, weight: 550))
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 32)
                        .offset(y: 26)
                        .transition(.blurReplace)
                }
            }
            .animation(.fade, value: failure)
            .padding(.bottom, 32)
        }
        .background { Color.violet.ignoresSafeArea() }
        .environment(\.colorScheme, .light)
        .preferredColorScheme(.dark)
        .task(id: failure) {
            guard failure != nil, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            failure = nil
        }
        .hotReload()
    }

    private func signIn(with kind: AccountKind) {
        attempt(kind) {
            try await moneta.backend.signIn(with: kind, returnURL: WebAuthenticationSession.returnURL) { start in
                try await webAuthenticationSession.moneta(start)
            }
        }
    }

    private func attempt(_ kind: AccountKind, _ signIn: @escaping () async throws -> Void) {
        signingIn = true
        failure = nil
        Task {
            defer { signingIn = false }
            do {
                try await signIn()
            } catch ASWebAuthenticationSessionError.canceledLogin, ASAuthorizationError.canceled, is CancellationError {
            } catch {
                failure = Backend.unavailable(error) ? "\(kind.name) isn't available yet." : "Could not sign in. Try again."
            }
        }
    }
}
