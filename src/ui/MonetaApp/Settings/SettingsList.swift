import Moneta
import SwiftUI

struct SettingsList: View {
    let signingOut: Bool
    let show: (SettingChoices.Page) -> Void
    let leave: () -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        rows.hotReload()
    }

    @ViewBuilder private var rows: some View {
        SettingGroup("Accounts") {
            if accountStore.account(.apple) != nil { SettingLine(title: "Using Sign in with Apple") {} }
            ForEach(accountStore.calendarAccounts) { account in
                let expired = account.status == .needsReauth
                SettingLink(title: account.email, value: expired ? "Sign in" : nil, urgent: expired) { show(.account(account)) }
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            ForEach(AccountKind.withCalendars, id: \.self) { kind in
                SettingAction(title: accountStore.linking == kind ? "Adding account…" : "Add \(kind.name) account", busy: accountStore.linking != nil) {
                    Task { await accountStore.link(kind, with: browser) }
                }
            }
        }
        SettingGroup("Connections") { Connections(show: show) }
        SettingGroup("Calendar") {
            ForEach(SettingSection.allCases) { section in SettingLink(title: section.title) { show(.section(section)) } }
            if !accountStore.needsCalendar { SettingLink(title: "Calendars") { show(.calendars) } }
        }
        SettingGroup("Moneta") {
            SettingAction(title: signingOut ? "Signing out…" : "Sign out", busy: signingOut, run: leave)
            SettingLink(title: "Delete account") { show(.deletion) }
        }
    }
}
