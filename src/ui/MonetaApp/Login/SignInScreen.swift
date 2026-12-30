import AuthenticationServices
import Moneta
import SwiftUI

struct SignInScreen: View {
    private static let boardHeight: CGFloat = 420
    #if DEBUG
    private static let demo = UserDefaults.standard.bool(forKey: "signInDemo")
    #else
    private static let demo = false
    #endif

    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.scenePhase) private var phase
    @AppStorage("offersApple") private var offersApple = false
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
            board.zIndex(1)
            VStack(spacing: 10) {
                if offersApple {
                    AppleButton { credential in
                        attempt(.apple) { try await credential.get().signIn() }
                    }
                    .disabled(signingIn)
                    .transition(.opacity)
                }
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
            ZStack {
                if let failure {
                    Text(failure)
                        .font(.allo(13, weight: 550))
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 32)
                        .transition(.blurReplace)
                } else {
                    Button(action: demoMode.start) {
                        Text("Try the demo")
                            .font(.allo(15, weight: 600))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 24)
                            .frame(minHeight: AppleButton.height)
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .disabled(signingIn)
                    .transition(.blurReplace)
                }
            }
            .frame(minHeight: AppleButton.height)
            .animation(.fade, value: failure)
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
        .padding(.top, 8)
        .background { Color.violet.ignoresSafeArea() }
        .environment(\.colorScheme, .light)
        .preferredColorScheme(.dark)
        .animation(.fade, value: offersApple)
        .task(id: phase) {
            guard phase == .active, !Self.demo, let kinds = try? await moneta.backend.signInKinds() else { return }
            offersApple = kinds.contains(.apple)
        }
        .task(id: failure) {
            guard failure != nil, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            failure = nil
        }
        .hotReload()
    }

    private var board: some View {
        GeometryReader { space in
            let scale = min(1, max(0.5, space.size.height / Self.boardHeight))
            CardBoard()
                .frame(width: space.size.width / scale, height: space.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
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
                if Self.demo { throw URLError(.notConnectedToInternet) }
                try await signIn()
            } catch ASWebAuthenticationSessionError.canceledLogin, ASAuthorizationError.canceled, is CancellationError {
            } catch {
                failure = Backend.unavailable(error) ? "\(kind.name) isn't available yet." : "Could not sign in. Try again."
            }
        }
    }
}
