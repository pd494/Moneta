import Moneta
import SwiftUI

struct SettingsList: View {
    let show: (SettingChoices.Page) -> Void
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("Accounts") {
                ForEach(accountStore.calendarAccounts) { account in
                    SettingRow(title: contactBook.names[account.email] ?? account.email, detail: detail(account), urgent: account.status == .needsReauth) {
                        show(.account(account))
                    } leading: {
                        Face(guest: EventForm.Guest(email: account.email, name: account.email), size: 36)
                    }
                }
                ForEach(AccountKind.withCalendars, id: \.self) { kind in
                    ActionRow(symbol: "plus", title: accountStore.linking == kind ? "Adding account…" : "Add \(kind.name) account", busy: accountStore.linking != nil) {
                        Task { await accountStore.link(kind, with: browser) }
                    }
                }
            }
            section("Connections") { Connections(show: show) }
            section("Calendar") {
                if let home = eventStore.home {
                    SettingRow("New events", symbol: "calendar.badge.plus", value: EventStore.label(home), dot: Tone(hex: home.backgroundColor).faint) { show(.home) }
                }
                SettingRow("Week starts on", symbol: "calendar", value: eventStore.weekStart.name) { show(.weekStart) }
            }
            section("App") {
                SettingRow("Appearance", symbol: "circle.lefthalf.filled", value: appearance.name) { show(.appearance) }
            }
        }
        .padding(.bottom, 14)
        .hotReload()
    }

    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.text(13, weight: 600)).foregroundStyle(Color.muted).padding(.horizontal, 6).accessibilityAddTraits(.isHeader)
            rows()
        }
    }

    private func detail(_ account: Account) -> String? {
        if account.status == .needsReauth { return "Needs a new sign-in" }
        return contactBook.names[account.email] == nil ? nil : account.email
    }
}
