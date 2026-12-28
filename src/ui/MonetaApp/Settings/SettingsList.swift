import Moneta
import SwiftUI

struct SettingsList: View {
    static let design = Design("Settings", count: 3)
    private static let iconInset = 30 + SettingIcon.size

    let signingOut: Bool
    let show: (SettingChoices.Page) -> Void
    let leave: () -> Void
    @AppStorage(Appearance.key) private var theme = Appearance.system

    var body: some View {
        Group {
            switch Self.design.pick {
            case 0: tiles
            case 1: cover
            default: cards
            }
        }
        .hotReload()
    }

    @ViewBuilder private var tiles: some View {
        if let account = accountStore.calendarAccounts.first { ProfileCard(account: account) }
        SettingTiles(entries: calendar + you, theme: theme, show: show)
        Button(action: leave) { Text(leaving).pill(.muted) }.buttonStyle(PressStyle()).disabled(signingOut).frame(maxWidth: .infinity)
        farewell
    }

    private var cover: some View {
        SettingCover {
            rows(calendar)
            Hairline(inset: 16).padding(.vertical, 8)
            rows(you)
            SettingAction(title: leaving, icon: .leave, busy: signingOut, run: leave)
            farewell.padding(.top, 20)
        }
    }

    @ViewBuilder private var cards: some View {
        if let account = accountStore.calendarAccounts.first { ProfileCard(account: account) }
        SettingGroup("You", inset: Self.iconInset) { rows(you) }
        SettingGroup("Calendar", inset: Self.iconInset) { rows(calendar) }
        SettingGroup { SettingAction(title: leaving, icon: .leave, busy: signingOut, run: leave) }
        farewell
    }

    private func rows(_ entries: [SettingEntry]) -> some View {
        ForEach(entries) { entry in
            SettingLink(title: entry.page.title, icon: entry.icon, value: entry.value, urgent: entry.urgent) { show(entry.page) }
        }
    }

    private var leaving: String { signingOut ? "Signing out…" : "Sign out" }

    private var you: [SettingEntry] {
        [
            SettingEntry(page: .accounts, icon: .accounts, accounts: accountStore.calendarAccounts),
            SettingEntry(page: .connections, icon: .connections, accounts: accountStore.accounts.filter { IssueStore.providers.contains($0.kind) }),
        ]
    }

    private var calendar: [SettingEntry] {
        let saved = preferences.saved
        let calendars = SettingEntry(page: .calendars, icon: .calendars, value: "\(eventStore.loaded.calendars.count(where: eventStore.isShown)) shown")
        return (accountStore.needsCalendar ? [] : [calendars]) + [
            SettingEntry(page: .section(.appearance), icon: .appearance, value: theme.name),
            SettingEntry(page: .section(.events), icon: .events, value: EventForm.length(.distantPast, .distantPast + Double(saved.eventMinutes * 60))),
            SettingEntry(page: .section(.alerts), icon: .alerts, value: saved.alerts && !eventAlerts.denied ? "On" : "Off"),
            SettingEntry(page: .section(.live), icon: .island, value: saved.live.kind == .none ? "Off" : "On"),
            SettingEntry(page: .section(.time), icon: .time, value: ZoneSearch.city(TimeZone.current.identifier)),
        ]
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

struct SettingEntry: Identifiable {
    let page: SettingChoices.Page
    let icon: SettingIcon
    var value: String?
    var urgent = false

    var id: SettingIcon { icon }
}

extension SettingEntry {
    init(page: SettingChoices.Page, icon: SettingIcon, accounts: [Account]) {
        let expired = accounts.contains { $0.status == .needsReauth }
        self.init(page: page, icon: icon, value: expired ? "Sign in" : accounts.isEmpty ? nil : "\(accounts.count)", urgent: expired)
    }
}
