import Moneta
import SwiftUI

struct SettingChoices: View {
    enum Page: Hashable {
        case account(Account), section(SettingSection), calendars, home, zone, secondZone, liveCalendars, deletion

        var title: String {
            switch self {
            case .account(let account): account.email
            case .section(let section): section.title
            case .calendars: "Calendars"
            case .home: "New events"
            case .zone: "Time zone"
            case .secondZone: "Second time zone"
            case .liveCalendars: "Dynamic Island calendars"
            case .deletion: "Delete account"
            }
        }

        static func == (one: Page, other: Page) -> Bool { one.title == other.title }

        func hash(into hasher: inout Hasher) { hasher.combine(title) }
    }

    let page: Page
    let show: (Page) -> Void
    let done: () -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
        .sensoryFeedback(.selection, trigger: eventStore.shown)
        .hotReload()
    }

    @ViewBuilder private func account(_ account: Account) -> some View {
        if accountStore.google.first(where: { $0.id == account.id })?.status == .needsReauth {
            Button { Task { await accountStore.link(.google, email: account.email, with: browser) } } label: {
                Text(accountStore.linking == .google ? "Signing in…" : "Sign in again").pill(.white, fill: .violet)
            }
            .buttonStyle(PressStyle())
            .disabled(accountStore.linking != nil)
            .padding(.horizontal, 6)
            .padding(.bottom, 12)
        }
        ForEach(eventStore.calendars(of: account), id: \.id) { calendar in
            choice(calendar, on: eventStore.isShown(calendar)) { eventStore.toggle(calendar) }
        }
        if accountStore.removable(account) {
            HoldToDelete(wide: .constant(true), verb: "remove", name: "account", delete: { remove(account) }, ask: {
                popups.ask(PopupQuestion(title: "Remove this account?", choices: [PopupChoice(title: "Remove", destructive: true) { remove(account) }]))
            })
                .padding(.horizontal, 6)
                .padding(.top, 20)
        }
    }

    @ViewBuilder private var home: some View {
        let accounts = accountStore.google.filter { account in eventStore.writable.contains { $0.account == account.id } }
        ForEach(accounts) { account in
            if accounts.count > 1 {
                Text(account.email)
                    .font(.text(13, weight: 600))
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 6)
                    .padding(.top, account.id == accounts.first?.id ? 0 : 20)
                    .padding(.bottom, 4)
            }
            ForEach(eventStore.writable.filter { $0.account == account.id }, id: \.id) { calendar in
                choice(calendar, on: calendar.id == eventStore.home?.id) {
                    eventStore.setHome(calendar)
                    done()
                }
            }
        }
    }

    private func choice(_ calendar: CalendarListEntry, on: Bool, pick: @escaping () -> Void) -> some View {
        Choice(title: EventStore.label(calendar), dot: Tone(hex: calendar.backgroundColor).faint, on: on, accent: .violetInk, action: pick)
    }

    private func remove(_ account: Account) {
        done()
        Task { await accountStore.unlink(account) }
    }
}
