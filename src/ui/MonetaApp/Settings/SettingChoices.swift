import Moneta
import SwiftUI

struct SettingChoices: View {
    enum Page: Hashable {
        case account(Account), section(SettingSection), calendars, home, zone, secondZone, deletion

        var title: String {
            switch self {
            case .account(let account): account.kind.hasCalendars ? "Account" : account.kind.name
            case .section(let section): section.title
            case .calendars: "Calendars"
            case .home: "New events"
            case .zone: "Time zone"
            case .secondZone: "Second time zone"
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
            case .deletion: AccountDeletion()
            }
        }
        .hotReload()
    }

    @ViewBuilder private func account(_ account: Account) -> some View {
        SettingGroup(account.email) {
            if accountStore.accounts.first(where: { $0.id == account.id })?.status == .needsReauth {
                SettingAction(title: accountStore.linking == account.kind ? "Signing in…" : "Sign in again", busy: accountStore.linking != nil) {
                    Task { await accountStore.link(account.kind, email: account.kind.hasCalendars ? account.email : nil, with: browser) }
                }
            }
            ForEach(eventStore.calendars(of: account), id: \.id) { CalendarLine(calendar: $0) }
        }
        if IssueStore.providers.contains(account.kind) {
            Caption("If you remove \(account.kind.name), your to-dos stay, but ticking one off won't close its issue.")
        }
        if accountStore.removable(account) {
            HoldToDelete(wide: .constant(true), verb: "remove", name: "account", delete: { remove(account) }, ask: {
                popups.ask(PopupQuestion(title: "Remove this account?", choices: [PopupChoice(title: "Remove", destructive: true) { remove(account) }]))
            })
                .padding(.horizontal, 6)
        }
    }

    private var home: some View {
        ForEach(accountStore.calendarAccounts.filter { account in eventStore.writable.contains { $0.account == account.id } }) { account in
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(account.email).padding(.horizontal, 6).padding(.bottom, 4)
                let calendars = eventStore.writable.filter { $0.account == account.id }
                ForEach(calendars, id: \.id) { calendar in
                    Choice(title: EventStore.label(calendar), dot: Tone(hex: calendar.backgroundColor).faint, last: calendar.id == calendars.last?.id, on: calendar.id == eventStore.home?.id, accent: .violetInk) {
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
