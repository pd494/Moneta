import Moneta
import SwiftUI

struct ProfileButton: View {
    let open: () -> Void

    private var expired: Bool { accountStore.accounts.contains { $0.status == .needsReauth } }

    var body: some View {
        Button(action: open) {
            ProfileFace(size: 30)
                .overlay(alignment: .topTrailing) {
                    if expired {
                        Circle().fill(Color.nowLine).stroke(Color.canvas, lineWidth: 2).frame(width: 10, height: 10)
                    }
                }
                .frame(height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Settings")
        .accessibilityValue(expired ? "An account needs a new sign-in" : "")
        .hotReload()
    }
}

struct ProfileFace: View {
    let size: CGFloat

    var body: some View {
        Group {
            if let account = accountStore.profile {
                AccountFace(account: account, size: size)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.47, weight: .bold))
                    .foregroundStyle(Color.soft)
                    .frame(width: size, height: size)
                    .background(Color.chipFill, in: .circle)
            }
        }
        .hotReload()
    }
}
