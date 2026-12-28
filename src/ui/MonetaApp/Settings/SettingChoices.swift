import Moneta
import SwiftUI

struct SettingChoices: View {
    enum Page: Hashable {
        case account(Account), section(SettingSection), calendars, home, zone, secondZone, liveCalendars, deletion

        var title: String {
            switch self {
            case .account: "Account"
            case .section(let section): section.title
            case .calendars: "Calendars"
            case .home: "New events"
            case .zone: "Time zone"
            case .secondZone: "Second time zone"
            case .liveCalendars: "Dynamic Island calendars"
            case .deletion: "Delete account"
            }
        }

        private var id: String { if case .account(let account) = self { account.id } else { title } }

        static func == (one: Page, other: Page) -> Bool { one.id == other.id }

        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    let page: Page
    let show: (Page) -> Void
    let done: () -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        Group {
            switch page {
            case .account(let account): self.account(account)
            case .section(let section): SettingRows(section: section, show: show)
            case .calendars: EmptyView()
            case .home: home
            case .zone: SettingZone(second: false, done: done)
            case .secondZone: SettingZone(second: true, done: done)
            case .liveCalendars: LiveCalendars()
            case .deletion: AccountDeletion()
            }
        }
        .hotReload()
    }

    @ViewBuilder private func account(_ account: Account) -> some View {
        SettingGroup(account.email) {
            if accountStore.google.first(where: { $0.id == account.id })?.status == .needsReauth {
                SettingAction(title: accountStore.linking == .google ? "Signing in…" : "Sign in again", busy: accountStore.linking != nil) {
                    Task { await accountStore.link(.google, email: account.email, with: browser) }
                }
            }
            ForEach(eventStore.calendars(of: account), id: \.id) { CalendarLine(calendar: $0) }
        }
        if accountStore.removable(account) {
            HoldToDelete(wide: .constant(true), verb: "remove", name: "account", delete: { remove(account) }, ask: {
                popups.ask(PopupQuestion(title: "Remove this account?", choices: [PopupChoice(title: "Remove", destructive: true) { remove(account) }]))
            })
                .padding(.horizontal, 6)
        }
    }

    private var home: some View {
        ForEach(accountStore.google.filter { account in eventStore.writable.contains { $0.account == account.id } }) { account in
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(account.email).padding(.horizontal, 6).padding(.bottom, 4)
                ForEach(eventStore.writable.filter { $0.account == account.id }, id: \.id) { calendar in
                    Choice(title: EventStore.label(calendar), dot: Tone(hex: calendar.backgroundColor).faint, on: calendar.id == eventStore.home?.id, accent: .violetInk) {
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
