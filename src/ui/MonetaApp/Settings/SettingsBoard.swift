import Moneta
import SwiftUI

struct SettingsBoard: View {
    private struct Picks: Equatable {
        let shown: [String: Bool]
        let home: String?
        let weekStart: WeekStart
        let appearance: Appearance
    }

    let show: (SettingChoices.Page) -> Void
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(accountStore.calendarAccounts) { account in
                VStack(alignment: .leading, spacing: 10) {
                    header(account)
                    Wrap { ForEach(eventStore.calendars(of: account), id: \.id, content: pill) }
                }
            }
            Wrap { ForEach(AccountKind.withCalendars, id: \.self, content: addAccount) }
            Connections(show: show).padding(.horizontal, -6)
            if let home = eventStore.home {
                section("New events go to", value: EventStore.label(home)) {
                    Wrap(spacing: 2) { ForEach(eventStore.writable, id: \.id) { swatch($0, on: $0.id == home.id) } }.padding(.leading, -5)
                }
            }
            section("Week starts on", value: eventStore.weekStart.name) { week }
            section("Appearance") {
                strip(Appearance.allCases, picked: appearance, text: \.name, name: \.name) { appearance = $0 }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .sensoryFeedback(.selection, trigger: Picks(shown: eventStore.shown, home: eventStore.home?.id, weekStart: eventStore.weekStart, appearance: appearance))
        .hotReload()
    }

    private func header(_ account: Account) -> some View {
        Button { show(.account(account)) } label: {
            HStack(spacing: 10) {
                Face(guest: EventForm.Guest(email: account.email, name: account.email), size: 28)
                Text(account.email).font(.rowValue).foregroundStyle(Color.cardInk).truncationMode(.middle)
                Spacer(minLength: 0)
                if account.status == .needsReauth { Text("Sign in again").font(.row).foregroundStyle(Color.nowLine).layoutPriority(1) }
                Image(systemName: "chevron.right").font(.symbol(12, weight: .bold)).foregroundStyle(Color.soft)
            }
            .lineLimit(1)
            .contentShape(.rect.inset(by: -8))
        }
        .buttonStyle(PressStyle())
    }

    private func addAccount(_ kind: AccountKind) -> some View {
        Button { Task { await accountStore.link(kind, with: browser) } } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.symbol(12, weight: .bold))
                Text(accountStore.linking == kind ? "Adding account…" : "\(kind.name) account")
            }
            .pill(.violetInk)
        }
        .buttonStyle(PressStyle())
        .disabled(accountStore.linking != nil)
        .accessibilityLabel("Add \(kind.name) account")
    }

    private func section(_ title: String, value: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(title).font(.rowValue).foregroundStyle(Color.cardInk).layoutPriority(1)
                Spacer(minLength: 0)
                if let value { Text(value).font(.row).foregroundStyle(Color.muted).contentTransition(.numericText()) }
            }
            .lineLimit(1)
            content()
        }
    }

    private func pill(_ calendar: CalendarListEntry) -> some View {
        let on = eventStore.isShown(calendar)
        let tone = Tone(hex: calendar.backgroundColor)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { eventStore.toggle(calendar) }
        } label: {
            Text(EventStore.label(calendar))
                .font(.text(14, weight: 600))
                .lineLimit(1)
                .foregroundStyle(on ? tone.onFaint : Color.muted)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(on ? tone.faint : Color.chipFill, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func swatch(_ calendar: CalendarListEntry, on: Bool) -> some View {
        let fill = Tone(hex: calendar.backgroundColor).faint
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { eventStore.setHome(calendar) }
        } label: {
            Circle()
                .fill(fill)
                .frame(width: 26, height: 26)
                .overlay { Circle().strokeBorder(Color.canvas, lineWidth: on ? 3 : 0) }
                .overlay { Circle().strokeBorder(fill, lineWidth: on ? 2 : 0).padding(-2) }
                .frame(width: 40, height: 40)
                .contentShape(.circle)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(EventStore.label(calendar))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var week: some View {
        strip(WeekStart.allCases, picked: eventStore.weekStart, text: \.letter, name: \.name) { day in
            withAnimation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.2)) { eventStore.setWeekStart(day) }
        }
    }

    private func strip<Option: Hashable>(
        _ options: [Option], picked: Option, text: @escaping (Option) -> String, name: @escaping (Option) -> String, pick: @escaping (Option) -> Void
    ) -> some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let on = option == picked
                Button { pick(option) } label: {
                    Text(text(option))
                        .font(.text(14, weight: 600))
                        .foregroundStyle(on ? .white : Color.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 34, minHeight: 34)
                        .background(on ? Color.violet : .clear, in: .capsule)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(name(option))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background(Color.chipFill, in: .capsule)
    }
}
