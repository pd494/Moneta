import AuthenticationServices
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
                SignInButton(title: "Continue with Google", primary: true, action: signInWithGoogle) {
                    Text("G").font(.allo(16, weight: 800))
                }
                .disabled(signingIn)
                SignInButton(title: "Continue with Outlook", primary: false) {
                    failure = "Outlook sign-in is coming soon."
                } icon: {
                    Image(systemName: "envelope.fill").font(.system(size: 13.5, weight: .semibold))
                }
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
            .animation(.easeOut(duration: 0.2), value: failure)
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

    private func signInWithGoogle() {
        signingIn = true
        failure = nil
        Task {
            defer { signingIn = false }
            do {
                try await moneta.backend.signIn(returnURL: "moneta://auth") { start in
                    try await webAuthenticationSession.authenticate(using: start, callback: .customScheme("moneta"), additionalHeaderFields: [:])
                }
            } catch ASWebAuthenticationSessionError.canceledLogin, is CancellationError {
            } catch {
                failure = "Could not sign in. Try again."
            }
        }
    }
}
