import Moneta
import SwiftUI

struct ProfileButton: View {
    static let place = Design("Picture", count: 2)

    var size: CGFloat = 30
    var reach: CGFloat?
    let open: () -> Void

    private var expired: Bool { accountStore.accounts.contains { $0.status == .needsReauth } }

    var body: some View {
        Button(action: open) {
            picture
                .frame(width: size, height: size)
                .overlay(alignment: .topTrailing) {
                    if expired {
                        Circle().fill(Color.nowLine).stroke(Color.canvas, lineWidth: 2).frame(width: 10, height: 10)
                    }
                }
                .frame(width: reach, height: reach ?? 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Settings")
        .accessibilityValue(expired ? "An account needs a new sign-in" : "")
        .hotReload()
    }

    @ViewBuilder private var picture: some View {
        if let account = accountStore.calendarAccounts.first {
            Face(guest: account.guest, size: size)
        } else {
            Image(systemName: "person.fill")
                .font(.system(size: size * 14 / 30, weight: .bold))
                .foregroundStyle(Color.soft)
                .frame(width: size, height: size)
                .background(Color.chipFill, in: .circle)
        }
    }
}
