import SwiftUI

struct SignInScreen: View {
    let signIn: () -> Void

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
                SignInButton(title: "Continue with Google", primary: true, action: signIn) {
                    Text("G").font(.allo(16, weight: 800))
                }
                SignInButton(title: "Continue with Outlook", primary: false, action: signIn) {
                    Image(systemName: "envelope.fill").font(.system(size: 13.5, weight: .semibold))
                }
            }
            .padding(.horizontal, 56)
        }
        .background { Color.violet.ignoresSafeArea() }
        .environment(\.colorScheme, .light)
        .preferredColorScheme(.dark)
        .hotReload()
    }
}
