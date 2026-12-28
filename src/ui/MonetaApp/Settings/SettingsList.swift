import Moneta
import SwiftUI

struct SettingsList: View {
    let show: (SettingChoices.Page) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(accountStore.calendarAccounts) { account in
                SettingRow(title: account.email, detail: detail(account), urgent: account.status == .needsReauth) {
                    show(.account(account))
                } leading: {
                    Face(guest: EventForm.Guest(email: account.email, name: account.email), size: 26)
                }
            }
            AddAccount(kind: .google)
            AddAccount(kind: .microsoft)
            if let home = eventStore.home {
                SettingRow("New events", symbol: "calendar.badge.plus", value: EventStore.label(home), dot: Tone(hex: home.backgroundColor).faint) { show(.home) }
            }
            SettingRow("Week starts on", symbol: "calendar", value: eventStore.weekStart.name) { show(.weekStart) }
        }
        .hotReload()
    }

    private func detail(_ account: Account) -> String {
        if account.status == .needsReauth { return "Needs a new sign-in" }
        let calendars = eventStore.calendars(of: account)
        return "Showing \(calendars.count(where: eventStore.isShown)) of \(calendars.count) calendars"
    }
}

private struct AddAccount: View {
    let kind: AccountKind
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        let linking = accountStore.linking == kind
        Button { Task { await accountStore.link(kind, with: browser) } } label: {
            HStack(spacing: 14) {
                SettingSymbol(name: "plus").frame(width: 26)
                Text(linking ? "Adding account…" : "Add \(kind.name) account").font(.row).foregroundStyle(Color.cardInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .disabled(accountStore.linking != nil)
        .hotReload()
    }
}
