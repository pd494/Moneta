import Moneta
import SwiftUI

struct SettingsList: View {
    private static let iconInset = 30 + SettingIcon.size

    let signingOut: Bool
    let show: (SettingChoices.Page) -> Void
    let leave: () -> Void

    var body: some View {
        Group {
            if let account = accountStore.calendarAccounts.first { ProfileCard(account: account) }
            SettingGroup("You", inset: Self.iconInset) {
                link("Accounts", .accounts, count: accountStore.calendarAccounts.count, expired: Self.expired(accountStore.calendarAccounts)) { show(.accounts) }
                link("Connections", .connections, count: connected.count, expired: Self.expired(connected)) { show(.connections) }
            }
            SettingGroup("Calendar", inset: Self.iconInset) {
                SettingLink(title: "Appearance", icon: .appearance) { show(.section(.appearance)) }
                SettingLink(title: "Calendars", icon: .calendars) { show(.calendars) }
                SettingLink(title: "Events", icon: .events) { show(.section(.events)) }
                SettingLink(title: "Alerts", icon: .alerts) { show(.section(.alerts)) }
                SettingLink(title: "Time and week", icon: .time) { show(.section(.time)) }
            }
            SettingGroup { SettingAction(title: signingOut ? "Signing out…" : "Sign out", icon: .leave, busy: signingOut, run: leave) }
            farewell
        }
        .hotReload()
    }

    private var connected: [Account] { accountStore.accounts.filter { IssueStore.providers.contains($0.kind) } }

    private static func expired(_ accounts: [Account]) -> Bool { accounts.contains { $0.status == .needsReauth } }

    private func link(_ title: String, _ icon: SettingIcon, count: Int, expired: Bool, open: @escaping () -> Void) -> some View {
        SettingLink(title: title, icon: icon, value: expired ? "Sign in" : count == 0 ? nil : "\(count)", urgent: expired, open: open)
    }

    private var farewell: some View {
        let app = Bundle.main.infoDictionary ?? [:]
        return VStack(spacing: 4) {
            Text("Have a good \(Date.now.formatted(.dateTime.weekday(.wide)))").font(.text(14, weight: 600))
            Text("Moneta \(app["CFBundleShortVersionString"] as? String ?? "") (\(app["CFBundleVersion"] as? String ?? ""))").font(.text(13, weight: 400, digits: true))
        }
        .foregroundStyle(Color.muted)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
