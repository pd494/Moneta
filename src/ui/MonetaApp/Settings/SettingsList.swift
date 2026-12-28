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
                link(.accounts, .accounts, accountStore.calendarAccounts)
                link(.connections, .connections, accountStore.accounts.filter { IssueStore.providers.contains($0.kind) })
                if healthStore.available { link(.health, .health) }
            }
            SettingGroup("Calendar", inset: Self.iconInset) {
                link(.section(.appearance), .appearance)
                if !accountStore.needsCalendar { link(.calendars, .calendars) }
                link(.section(.events), .events)
                link(.section(.alerts), .alerts)
                link(.section(.live), .island)
                link(.section(.time), .time)
            }
            SettingGroup { SettingAction(title: signingOut ? "Signing out…" : "Sign out", icon: .leave, busy: signingOut, run: leave) }
            farewell
        }
        .hotReload()
    }

    private func link(_ page: SettingChoices.Page, _ icon: SettingIcon, _ accounts: [Account]) -> some View {
        let expired = accounts.contains { $0.status == .needsReauth }
        return SettingLink(title: page.title, icon: icon, value: expired ? "Sign in" : accounts.isEmpty ? nil : "\(accounts.count)", urgent: expired) { show(page) }
    }

    private func link(_ page: SettingChoices.Page, _ icon: SettingIcon) -> some View {
        SettingLink(title: page.title, icon: icon) { show(page) }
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
