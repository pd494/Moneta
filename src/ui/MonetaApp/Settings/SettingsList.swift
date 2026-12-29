import Moneta
import SwiftUI

struct SettingsList: View {
    private static let iconInset = 30 + SettingIcon.size

    let signingOut: Bool
    let show: (SettingChoices.Page) -> Void
    let leave: () -> Void

    var body: some View {
        Group {
            if let account = accountStore.profile { ProfileCard(account: account) }
            SettingGroup(inset: Self.iconInset) {
                if !accountStore.needsCalendar { link(.calendars, .calendars) }
                link(.section(.events), .events)
                link(.section(.alerts), .alerts)
                link(.section(.live), .island)
                link(.section(.time), .time)
                link(.section(.appearance), .appearance)
            }
            SettingGroup(inset: Self.iconInset) {
                link(.accounts, .accounts, accountStore.calendarAccounts)
                link(.connections, .connections, accountStore.accounts.filter { AccountKind.connections.contains($0.kind) })
                SettingAction(title: signingOut ? "Signing out…" : "Sign out", icon: .leave, busy: signingOut, run: leave)
            }
            version
        }
        .hotReload()
    }

    private func link(_ page: SettingChoices.Page, _ icon: SettingIcon, _ accounts: [Account] = []) -> some View {
        let expired = accounts.contains { $0.status == .needsReauth }
        return SettingLink(title: page.title, icon: icon, value: expired ? "Sign in" : nil, urgent: expired) { show(page) }
    }

    private var version: some View {
        let app = Bundle.main.infoDictionary ?? [:]
        return Text("Moneta \(app["CFBundleShortVersionString"] as? String ?? "") (\(app["CFBundleVersion"] as? String ?? ""))")
            .font(.text(13, weight: 400, digits: true))
            .foregroundStyle(Color.muted)
            .frame(maxWidth: .infinity)
    }
}
