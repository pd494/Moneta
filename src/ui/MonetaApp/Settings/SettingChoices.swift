import Moneta
import SwiftUI

struct SettingChoices: View {
    enum Page: Hashable {
        case accounts, connections, health, account(Account), section(SettingSection), calendars, home, duration, zone, secondZone, liveCalendars, booking, deletion

        var title: String {
            switch self {
            case .accounts: "Accounts"
            case .connections: "Connections"
            case .health: "Health"
            case .account(let account): account.kind.hasCalendars ? "Account" : account.kind.name
            case .section(let section): section.title
            case .calendars: "Calendars"
            case .home: "Default calendar"
            case .duration: "Default duration"
            case .zone: "Time zone"
            case .secondZone: "Second time zone"
            case .liveCalendars: "Dynamic Island calendars"
            case .booking: "Booking page"
            case .deletion: "Delete account"
            }
        }

        private var id: String { if case .account(let account) = self { account.id } else { title } }

        static func == (one: Page, other: Page) -> Bool { one.id == other.id }

        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    let page: Page
    let show: (Page) -> Void
    let leaveEverywhere: () -> Void
    let done: () -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        Group {
            switch page {
            case .accounts: AccountsPage(show: show, leaveEverywhere: leaveEverywhere)
            case .connections: ConnectionsPage(show: show)
            case .health: HealthSettings()
            case .account(let account): self.account(account)
            case .section(let section): SettingRows(section: section, show: show)
            case .calendars: EmptyView()
            case .home: home
            case .duration: DefaultDuration()
            case .zone: SettingZone(second: false, done: done)
            case .secondZone: SettingZone(second: true, done: done)
            case .liveCalendars: LiveCalendars()
            case .booking: BookingSettings()
            case .deletion: AccountDeletion()
            }
        }
        .hotReload()
    }

    @ViewBuilder private func account(_ account: Account) -> some View {
        let calendars = eventStore.calendars(of: account)
        SettingGroup {
            HStack(spacing: 14) {
                if account.kind.hasCalendars { AccountFace(account: account, size: 40) } else { ConnectionMark(size: 26) }
                AccountWords(account: account)
            }
            .settingRow()
            .accessibilityElement(children: .combine)
            if accountStore.accounts.first(where: { $0.id == account.id })?.status == .needsReauth {
                SettingAction(title: accountStore.linking == account.kind ? "Signing in…" : "Sign in again", busy: accountStore.linking != nil) {
                    Task { await accountStore.link(account.kind, email: account.kind.hasCalendars ? account.email : nil, with: browser) }
                }
            }
        }
        if !calendars.isEmpty { CalendarStack(title: "Calendars", calendars: calendars) }
        if accountStore.removable(account) {
            HoldToDelete(wide: .constant(true), verb: "remove", name: "account", delete: { remove(account) }, ask: {
                popups.ask(PopupQuestion(title: "Remove this account?", choices: [PopupChoice(title: "Remove", destructive: true) { remove(account) }]))
            })
        } else {
            SettingCard(footer: "You sign in with this account. To disconnect it, delete your Moneta account.") {
                SettingLink(title: "Delete account") { show(.deletion) }
            }
        }
    }

    private var home: some View {
        ForEach(accountStore.calendarAccounts.filter { account in eventStore.writable.contains { $0.account == account.id } }) { account in
            let calendars = eventStore.writable.filter { $0.account == account.id }
            SettingGroup(account.email) {
                ForEach(calendars, id: \.id) { calendar in
                    SettingPick(title: EventStore.label(calendar, underAccount: true), dot: Tone(hex: calendar.backgroundColor).faint, on: calendar.id == eventStore.home?.id) {
                        eventStore.setHome(calendar)
                        done()
                    }
                }
            }
        }
    }

    private func remove(_ account: Account) {
        done()
        Task { await accountStore.unlink(account) }
    }
}

private struct DefaultDuration: View {
    var body: some View {
        @Bindable var preferences = preferences
        Group {
            LengthSetter(
                minutes: Binding { preferences.saved.eventMinutes } set: { if let minutes = $0 { preferences.saved.eventMinutes = minutes } },
                tone: Tone(hex: eventStore.home?.backgroundColor), removable: false, most: 240)
                .padding(.leading, 36)
                .padding(.vertical, 12)
            SettingSwitch(title: "End early", note: "By 5 or 10 minutes", on: $preferences.saved.endsEarly)
        }
        .hotReload()
    }
}
