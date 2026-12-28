import Moneta
import SwiftUI

struct CalendarDetails: View {
    private let opened: CalendarListEntry
    @State private var name: String
    @State private var about: String
    @State private var copied = false
    @FocusState private var naming: Bool
    @FocusState private var describing: Bool
    @Environment(\.dismiss) private var dismiss

    init(_ calendar: CalendarListEntry) {
        opened = calendar
        _name = State(initialValue: EventStore.label(calendar))
        _about = State(initialValue: calendar.description ?? "")
    }

    private var current: CalendarListEntry? { eventStore.loaded.calendars.first { $0.id == opened.id } }
    private var calendar: CalendarListEntry { current ?? opened }

    var body: some View {
        let removal = calendar.removal(for: calendarStore.me(on: calendar))
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CalendarNameField(name: $name, tone: Tone(hex: calendar.backgroundColor), focused: $naming) { naming = false } trailing: {}
                if !calendar.owned { Caption("Only you see this name and color.") }
                CalendarColors(chosen: calendar.backgroundColor) { calendarStore.edit(calendar, CalendarEdit(color: $0)) }
                    .padding(.vertical, 10)
                if calendar.owned { description }
                NavigationLink { CalendarAlerts(opened: calendar) } label: {
                    PageLine(symbol: minutes.isEmpty ? "bell" : "bell.fill", text: alerts)
                }
                NavigationLink { AllDayAlerts(calendar: calendar) } label: { PageLine(symbol: "sun.max", text: allDayAlerts) }
                NavigationLink { CalendarEmails(opened: calendar) } label: { PageLine(symbol: "envelope", text: emails) }
                if let zone {
                    if calendar.owned {
                        NavigationLink { CalendarZone(calendar: calendar) } label: { PageLine(symbol: "globe", text: zone) }
                    } else {
                        Line(symbol: "globe") { RowText(zone) }.accessibilityLabel("Time zone, \(zone)")
                    }
                }
                if calendar.owned {
                    NavigationLink { CalendarSharing(calendar: calendar) } label: { PageLine(symbol: "person.2", text: sharing) }
                } else {
                    Line(symbol: "eye") { RowText(access) }
                }
                Button(action: copyAddress) {
                    Line(symbol: copied ? "checkmark" : "link", tint: copied ? .violetInk : .soft) { RowText(copied ? "Copied" : "Copy calendar ID") }.contentShape(.rect)
                }
                if let removal {
                    HoldToDelete(
                        wide: .constant(true), verb: removal == .delete ? "delete" : "unsubscribe",
                        name: removal == .delete ? "calendar" : "from calendar", delete: remove) { ask(removal) }
                        .padding(.top, 28)
                    if removal == .delete { Caption("This deletes its events for everyone.") }
                }
            }
            .buttonStyle(PressStyle())
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .calendarPage("Calendar")
        .task { if calendar.owned { await calendarStore.loadSharing(of: opened) } }
        .onChange(of: naming) { _, typing in if !typing { rename() } }
        .onChange(of: EventStore.label(calendar)) { _, label in if !naming { name = label } }
        .onChange(of: calendar.description) { _, text in if !describing { about = text ?? "" } }
        .onChange(of: describing) { _, typing in if !typing { describe() } }
        .onDisappear {
            rename()
            describe()
        }
        .hotReload()
    }

    private var description: some View {
        Line(symbol: "text.alignleft") {
            TextField("", text: $about, prompt: Text("Add a description").font(.row).foregroundStyle(Color.hint), axis: .vertical)
                .font(.row)
                .foregroundStyle(Color.cardInk)
                .tint(.violet)
                .lineLimit(1...6)
                .focused($describing)
                .accessibilityLabel("Description")
        }
    }

    private var allDayAlerts: String {
        let chosen = preferences.saved.allDayAlerts[calendar.id] ?? []
        return chosen.isEmpty ? "No all-day alerts" : chosen.sorted().map(AllDayAlerts.name).joined(separator: ", ")
    }

    private var emails: String {
        let count = calendar.emails.count
        return count == 0 ? "No emails" : "Emails for \(count) \(count == 1 ? "thing" : "things")"
    }

    private func copyAddress() {
        UIPasteboard.general.string = calendar.id
        withAnimation(.snappy(duration: 0.22)) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.snappy(duration: 0.22)) { copied = false }
        }
    }

    private func describe() {
        guard let current, current.owned else { return }
        let typed = about.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed != (current.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines) { calendarStore.edit(current, CalendarEdit(description: typed)) }
    }

    private var minutes: [Int] { EventForm.minutes(calendar.defaultReminders ?? []) }

    private var alerts: String { minutes.isEmpty ? "No alerts" : EventForm.alertText(minutes) }

    private var zone: String? {
        calendar.timeZone.map { TimeZone(identifier: $0)?.localizedName(for: .generic, locale: .current) ?? $0 }
    }

    private var sharing: String {
        guard let people = calendarStore.people(on: calendar) else { return "Shared with" }
        return switch people.count {
        case 0: "Not shared"
        case 1: people[0].scope.type == .user ? "Shared with 1 person" : "Shared with \(people[0].name)"
        default: "Shared with \(people.count) people"
        }
    }

    private var access: String {
        switch calendar.accessRole {
        case .writer: "You can make changes"
        case .reader: "You can see details"
        default: "You can see busy times"
        }
    }

    private func rename() {
        guard let current else { return }
        let label = EventStore.label(current), typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        name = typed.isEmpty ? label : typed
        if name != label { calendarStore.edit(current, CalendarEdit(name: name)) }
    }

    private func ask(_ removal: CalendarRemoval) {
        let deletes = removal == .delete
        popups.ask(PopupQuestion(
            title: deletes ? "Delete this calendar?" : "Unsubscribe from this calendar?",
            message: deletes ? "This deletes its events for everyone." : nil,
            choices: [PopupChoice(title: deletes ? "Delete" : "Unsubscribe", destructive: true, run: remove)]))
    }

    private func remove() {
        calendarStore.remove(calendar)
        dismiss()
    }
}

private struct PageLine: View {
    let symbol: String
    let text: String

    var body: some View {
        Line(symbol: symbol) {
            HStack(spacing: 8) {
                RowText(text)
                Image(systemName: "chevron.right").font(.symbol(12, weight: .bold)).foregroundStyle(Color.soft)
            }
        }
        .contentShape(.rect)
        .hotReload()
    }
}

struct CalendarNameField<Trailing: View>: View {
    @Binding var name: String
    let tone: Tone
    var focused: FocusState<Bool>.Binding
    let submit: () -> Void
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            ColorDot(tone: tone, size: 12, checked: false).frame(width: 22)
            TextField("", text: $name, prompt: Text("Calendar name").font(.text(22, weight: 400)).foregroundStyle(Color.hint), axis: .vertical)
                .font(.text(22, weight: 600))
                .foregroundStyle(Color.cardInk)
                .tint(tone.faint)
                .focused(focused)
                .submitLabel(.done)
                .onReturn(in: $name) { _ in submit() }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityLabel("Calendar name")
            trailing
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .hotReload()
    }
}

struct CalendarColors: View {
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 8)

    let chosen: String?
    let pick: (String) -> Void

    var body: some View {
        let current = CalendarColor.named(chosen)
        LazyVGrid(columns: Self.columns, spacing: 0) {
            ForEach(CalendarColor.all) { swatch($0.hex, $0.name, on: $0.id == current?.id) }
        }
        .sensoryFeedback(.selection, trigger: chosen)
        .hotReload()
    }

    private func swatch(_ hex: String, _ name: String, on: Bool) -> some View {
        Button { if !on { pick(hex) } } label: {
            ColorDot(tone: Tone(hex: hex), size: 28, checked: on)
                .frame(maxWidth: .infinity, minHeight: 42)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct CalendarAlerts: View {
    let opened: CalendarListEntry

    private var calendar: CalendarListEntry { eventStore.loaded.calendars.first { $0.id == opened.id } ?? opened }
    private var saved: [Reminder] { calendar.defaultReminders ?? [] }

    var body: some View {
        let minutes = EventForm.minutes(saved)
        let full = saved.count >= EventForm.mostReminders
        ScrollView {
            VStack(spacing: 0) {
                Caption("Used when an event has no alerts of its own.")
                ReminderChoices(picked: minutes, full: full, accent: .violetInk) { toggle($0, on: minutes.contains($0)) }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .calendarPage("Alerts")
        .hotReload()
    }

    private func toggle(_ minute: Int, on: Bool) {
        let reminders = on ? saved.filter { $0.minutes != minute } : saved + [Reminder(argument: "popup:\(minute)")!]
        calendarStore.edit(calendar, CalendarEdit(reminders: reminders))
    }
}
