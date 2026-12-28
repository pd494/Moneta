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
            ForEach(accountStore.google) { account in
                let expired = account.status == .needsReauth
                SettingLink(title: account.email, value: expired ? "Sign in" : nil, urgent: expired) { show(.account(account)) }
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            SettingAction(title: accountStore.linking == .google ? "Adding account…" : "Add Google account", busy: accountStore.linking != nil) {
                Task { await accountStore.link(.google, with: browser) }
            }
        }
        SettingGroup("Calendar") {
            ForEach(SettingSection.allCases) { section in SettingLink(title: section.title) { show(.section(section)) } }
            SettingLink(title: "Calendars") { show(.calendars) }
        }
        SettingGroup("Moneta") {
            SettingAction(title: signingOut ? "Signing out…" : "Sign out", busy: signingOut, run: leave)
            SettingLink(title: "Delete account") { show(.deletion) }
        }
    }
}
