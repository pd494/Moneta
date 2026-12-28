import Moneta
import SwiftUI

struct SettingChoices: View {
    enum Page: Equatable {
        case account(Account), home, weekStart, appearance, deletion

        var title: String {
            switch self {
            case .account(let account): account.kind.hasCalendars ? account.email : account.kind.name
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
        if accountStore.accounts.first(where: { $0.id == account.id })?.status == .needsReauth {
            Button { Task { await accountStore.link(account.kind, with: browser) } } label: {
                Text(accountStore.linking == account.kind ? "Signing in…" : "Sign in again").pill(.white, fill: .violet)
            }
            .buttonStyle(PressStyle())
            .disabled(accountStore.linking != nil)
            .padding(.horizontal, 6)
            .padding(.bottom, 12)
        }
        ForEach(eventStore.calendars(of: account), id: \.id) { calendar in
            choice(calendar, on: eventStore.isShown(calendar)) { eventStore.toggle(calendar) }
        }
        if IssueStore.providers.contains(account.kind) {
            Text("Your to-dos stay if you remove \(account.kind.name). Ticking one off no longer closes its issue.")
                .font(.row)
                .foregroundStyle(Color.muted)
                .padding(.horizontal, 6)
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
        let accounts = accountStore.calendarAccounts.filter { account in eventStore.writable.contains { $0.account == account.id } }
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

    private var weekStart: some View {
        options(WeekStart.allCases, picked: eventStore.weekStart, name: \.name, pick: eventStore.setWeekStart)
    }

    private var looks: some View {
        options(Appearance.allCases, picked: appearance, name: \.name) { appearance = $0 }
    }

    private func options<Option: Hashable>(_ all: [Option], picked: Option, name: KeyPath<Option, String>, pick: @escaping (Option) -> Void) -> some View {
        ForEach(all, id: \.self) { option in
            Choice(title: option[keyPath: name], on: option == picked, accent: .violet) {
                pick(option)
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
