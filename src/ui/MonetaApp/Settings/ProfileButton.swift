import Moneta
import SwiftUI

struct ProfileButton: View {
    static let place = Design("Picture", count: 2)

    let open: () -> Void

    private var expired: Bool { accountStore.accounts.contains { $0.status == .needsReauth } }

    var body: some View {
        Button(action: open) {
            picture
                .frame(width: 30, height: 30)
                .overlay(alignment: .topTrailing) {
                    if expired {
                        Circle().fill(Color.nowLine).stroke(Color.canvas, lineWidth: 2).frame(width: 10, height: 10).offset(x: 2, y: -2)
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

    @ViewBuilder private var picture: some View {
        if let email = accountStore.calendarAccounts.first?.email {
            Face(guest: EventForm.Guest(email: email, name: email), size: 30)
        } else {
            Image(systemName: "person.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.soft)
                .frame(width: 30, height: 30)
                .background(Color.chipFill, in: .circle)
        }
    }
}
