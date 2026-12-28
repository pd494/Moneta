import Moneta
import SwiftUI

struct SettingsList: View {
    let show: (SettingChoices.Page) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(accountStore.google) { account in
                SettingRow(title: contactBook.names[account.email] ?? account.email, detail: detail(account), urgent: account.status == .needsReauth) {
                    show(.account(account))
                } leading: {
                    Face(guest: EventForm.Guest(email: account.email, name: account.email), size: 36)
                }
            }
            AddAccount()
            if let home = eventStore.home {
                SettingRow("New events", symbol: "calendar.badge.plus", value: EventStore.label(home), dot: Tone(hex: home.backgroundColor).faint) { show(.home) }
            }
            SettingRow("Week starts on", symbol: "calendar", value: eventStore.weekStart.name) { show(.weekStart) }
        }
        .hotReload()
    }

    private func detail(_ account: Account) -> String? {
        if account.status == .needsReauth { return "Needs a new sign-in" }
        return contactBook.names[account.email] == nil ? nil : account.email
    }
}

private struct AddAccount: View {
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        let linking = accountStore.linking == .google
        Button { Task { await accountStore.link(.google, with: browser) } } label: {
            HStack(spacing: 12) {
                SettingSymbol(name: "plus").frame(width: 36)
                Text(linking ? "Adding account…" : "Add Google account").font(.row).foregroundStyle(Color.cardInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .disabled(linking)
        .hotReload()
    }
}
