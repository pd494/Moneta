import Moneta
import SwiftUI

struct Connections: View {
    let show: (SettingChoices.Page) -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        ForEach(IssueStore.providers, id: \.self, content: row)
    }

    @ViewBuilder private func row(_ provider: AccountKind) -> some View {
        if let account = accountStore.account(provider) {
            let expired = account.status == .needsReauth
            SettingLink(title: provider.name, value: expired ? "Sign in" : account.email, urgent: expired) { show(.account(account)) }
        } else {
            SettingAction(title: accountStore.linking == provider ? "Connecting…" : "Connect \(provider.name)", busy: accountStore.linking != nil) {
                Task { await accountStore.link(provider, with: browser) }
            }
        }
    }
}
