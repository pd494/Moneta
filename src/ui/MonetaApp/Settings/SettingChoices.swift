import Moneta
import SwiftUI

struct SettingChoices: View {
    enum Page: Equatable {
        case account(Account), home, weekStart, appearance, deletion

        var title: String {
            switch self {
            case .account(let account): account.email
            case .home: "New events"
            case .weekStart: "Week starts on"
            case .appearance: "Appearance"
            case .deletion: "Delete account"
            }
        }

        static func == (one: Page, other: Page) -> Bool { one.title == other.title }
    }

    let page: Page
    let done: () -> Void
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @State private var askingRemoval = false
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch page {
            case .account(let account): self.account(account)
            case .home: home
            case .weekStart: weekStart
            case .appearance: looks
            case .deletion: AccountDeletion()
            }
        }
        .sensoryFeedback(.selection, trigger: eventStore.shown)
        .hotReload()
    }

    @ViewBuilder private func account(_ account: Account) -> some View {
        if accountStore.google.first(where: { $0.id == account.id })?.status == .needsReauth {
            Button { Task { await accountStore.link(.google, with: browser) } } label: {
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
            HoldToDelete(wide: .constant(true), name: "account", verb: "remove", delete: { remove(account) }, ask: { askingRemoval = true })
                .padding(.top, 20)
                .confirmationDialog("Remove this account?", isPresented: $askingRemoval, titleVisibility: .visible) {
                    Button("Remove account", role: .destructive) { remove(account) }
                }
        }
    }

    @ViewBuilder private var home: some View {
        let accounts = accountStore.google.filter { account in eventStore.writable.contains { $0.account == account.id } }
        ForEach(accounts) { account in
            if accounts.count > 1 {
                Text(account.email)
                    .font(.allo(13, weight: 600))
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

    private var weekStart: some View {
        ForEach(WeekStart.allCases, id: \.self) { day in
            Choice(title: day.name, on: day == eventStore.weekStart, accent: .violet) {
                eventStore.setWeekStart(day)
                done()
            }
        }
    }

    private var looks: some View {
        ForEach(Appearance.allCases, id: \.self) { look in
            Choice(title: look.name, on: look == appearance, accent: .violet) {
                appearance = look
                done()
            }
        }
    }

    private func choice(_ calendar: CalendarListEntry, on: Bool, pick: @escaping () -> Void) -> some View {
        Choice(title: EventStore.label(calendar), dot: Tone(hex: calendar.backgroundColor).faint, on: on, accent: .violet, action: pick)
    }

    private func remove(_ account: Account) {
        done()
        Task { await accountStore.unlink(account) }
    }
}
