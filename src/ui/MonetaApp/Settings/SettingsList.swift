import Moneta
import SwiftUI

struct SettingsList: View {
    let show: (SettingChoices.Page) -> Void
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        VStack(spacing: 0) {
            ForEach(accountStore.calendarAccounts) { account in
                SettingRow(title: contactBook.names[account.email] ?? account.email, detail: detail(account), urgent: account.status == .needsReauth) {
                    show(.account(account))
                } leading: {
                    Face(guest: account.guest, size: 36)
                }
            }
            ForEach(AccountKind.withCalendars, id: \.self) { kind in
                ActionRow(symbol: "plus", title: accountStore.linking == kind ? "Adding account…" : "Add \(kind.name) account", busy: accountStore.linking != nil) {
                    Task { await accountStore.link(kind, with: browser) }
                }
            }
            Connections(show: show)
            if let home = eventStore.home {
                SettingRow("New events", symbol: "calendar.badge.plus", value: EventStore.label(home), dot: Tone(hex: home.backgroundColor).faint) { show(.home) }
            }
            SettingRow("Week starts on", symbol: "calendar", value: eventStore.weekStart.name) { show(.weekStart) }
            SettingRow("Appearance", symbol: "circle.lefthalf.filled", value: appearance.name) { show(.appearance) }
        }
        .hotReload()
    }

    private func detail(_ account: Account) -> String? {
        if account.status == .needsReauth { return "Needs a new sign-in" }
        return contactBook.names[account.email] == nil ? nil : account.email
    }
}
