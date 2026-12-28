import Moneta
import SwiftUI

struct Connections: View {
    let show: (SettingChoices.Page) -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        VStack(spacing: 0) { ForEach(IssueStore.providers, id: \.self, content: row) }.hotReload()
    }

    private func row(_ provider: AccountKind) -> some View {
        let account = accountStore.account(provider)
        let expired = account?.status == .needsReauth
        let invite = accountStore.linking == provider ? "Connecting…" : "Connect"
        return SettingRow(title: provider.name, detail: expired ? "Needs a new sign-in" : account?.email ?? "Issues as to-dos", urgent: expired, invite: account == nil ? invite : nil) {
            if let account { show(.account(account)) } else { Task { await accountStore.link(provider, with: browser) } }
        } leading: {
            SourceMark(source: provider == .linear ? .linear : .pullRequest, size: 20)
        }
        .disabled(accountStore.linking != nil)
    }
}
