import Moneta
import SwiftUI

struct SettingsList: View {
    let spread: Bool
    let show: (SettingChoices.Page) -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            section("Accounts") {
                if accountStore.account(.apple) != nil { AppleAccount() }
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
            }
            section("Connections") { Connections(show: show) }
            if spread {
                ForEach(SettingSection.allCases) { group in section(group.title) { SettingRows(section: group, show: show) } }
                section("Calendars") { calendars }
            } else {
                section("Settings") {
                    ForEach(SettingSection.allCases) { group in
                        SettingRow(title: group.title, detail: group.note) { show(.section(group)) } leading: { SettingSymbol(name: group.symbol) }
                    }
                    calendars
                }
            }
        }
        .padding(.bottom, 14)
        .hotReload()
    }

    private var calendars: some View {
        SettingRow(title: "Calendars", detail: "Names, colors, alerts and sharing") { show(.calendars) } leading: { SettingSymbol(name: "square.stack.fill") }
    }

    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.text(13, weight: 600)).foregroundStyle(Color.muted).padding(.horizontal, 6).accessibilityAddTraits(.isHeader)
            rows()
        }
    }

    private func detail(_ account: Account) -> String? {
        if account.status == .needsReauth { return "Needs a new sign-in" }
        return contactBook.names[account.email] == nil ? nil : account.email
    }
}
