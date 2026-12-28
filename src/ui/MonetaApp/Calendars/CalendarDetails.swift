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
        let outlook = eventStore.isOutlook(calendar.id)
        let removal = outlook ? nil : calendar.removal(for: calendarStore.me(on: calendar))
        SettingPage(title: "Calendar", headed: false) {
            VStack(alignment: .leading, spacing: 0) {
                CalendarNameField(name: $name, tone: Tone(hex: calendar.backgroundColor), focused: $naming) { naming = false } trailing: {}.disabled(outlook && !calendar.owned)
                if !outlook {
                    if !calendar.owned { Caption("Only you see this name and color.") }
                    CalendarColors(chosen: calendar.backgroundColor) { calendarStore.edit(calendar, CalendarEdit(color: $0)) }.padding(.top, 10)
                }
            }
            SettingGroup("Alerts") {
                if !outlook { link("Events", alerts) { CalendarAlerts(opened: calendar) } }
                link("All-day events", allDayAlerts) { AllDayAlerts(calendar: calendar) }
                if !outlook { link("Emails", emails) { CalendarEmails(opened: calendar) } }
            }
            SettingGroup("Details") {
                if calendar.owned {
                    if !outlook { description }
                    link("Shared with", sharing) { CalendarSharing(calendar: calendar) }
                } else {
                    fact("You can", access)
                }
                if let zone {
                    if calendar.owned { link("Time zone", zone) { CalendarZone(calendar: calendar) } } else { fact("Time zone", zone) }
                }
                SettingAction(title: copied ? "Copied" : "Copy calendar ID", run: copyAddress).contentTransition(.opacity)
            }
            if let removal {
                VStack(alignment: .leading, spacing: 0) {
                    HoldToDelete(
                        wide: .constant(true), verb: removal == .delete ? "delete" : "unsubscribe",
                        name: removal == .delete ? "calendar" : "from calendar", delete: remove) { ask(removal) }
                        .padding(.horizontal, 6)
                    if removal == .delete { Caption("This deletes its events for everyone.") }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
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

    private func link(_ title: String, _ value: String, @ViewBuilder page: () -> some View) -> some View {
        NavigationLink(destination: page) { SettingLinkLine(title: title, value: value) }.buttonStyle(RowPress())
    }

    private func fact(_ title: String, _ value: String) -> some View {
        SettingLine(title: title) { Text(value).font(.row).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle) }.accessibilityElement(children: .combine)
    }

    private var description: some View {
        TextField("", text: $about, prompt: Text("Add a description").font(.row).foregroundStyle(Color.hint), axis: .vertical)
            .font(.row)
            .foregroundStyle(Color.cardInk)
            .tint(.violet)
            .lineLimit(1...6)
            .focused($describing)
            .settingRow()
            .accessibilityLabel("Description")
    }

    private var allDayAlerts: String {
        let chosen = preferences.saved.allDayAlerts[calendar.id] ?? []
        return chosen.isEmpty ? "None" : chosen.count == 1 ? AllDayAlerts.name(chosen[0]) : "\(chosen.count) alerts"
    }

    private var emails: String { calendar.emails.isEmpty ? "None" : "\(calendar.emails.count) on" }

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

    private var alerts: String { minutes.isEmpty ? "None" : EventForm.alertText(minutes) }

    private var zone: String? {
        calendar.timeZone.map(ZoneSearch.city)
    }

    private var sharing: String {
        guard let people = calendarStore.people(on: calendar) else { return "" }
        return switch people.count {
        case 0: "Only you"
        case 1: people[0].scope.type == .user ? "1 person" : people[0].name
        default: "\(people.count) people"
        }
    }

    private var access: String {
        switch calendar.accessRole {
        case .writer: "Make changes"
        case .reader: "See details"
        default: "See busy times"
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

struct CalendarNameField<Trailing: View>: View {
    @Binding var name: String
    let tone: Tone
    var focused: FocusState<Bool>.Binding
    let submit: () -> Void
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            ColorDot(tone: tone, size: 12, checked: false)
            TextField("", text: $name, prompt: Text("Calendar name").font(.text(22, weight: 400)).foregroundStyle(Color.hint), axis: .vertical)
                .font(.text(22, weight: 600))
                .foregroundStyle(Color.cardInk)
                .tint(tone.faint)
                .focused(focused)
                .submitLabel(.done)
                .onReturn(in: $name) { _ in submit() }
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .accessibilityLabel("Calendar name")
            trailing
        }
        .padding(.horizontal, 6)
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
        SettingPage(title: "Alerts") {
            VStack(spacing: 0) {
                Caption("Used when an event has no alerts of its own.")
                ReminderChoices(picked: minutes, full: full, accent: .violetInk) { toggle($0, on: minutes.contains($0)) }
            }
        }
        .hotReload()
    }

    private func toggle(_ minute: Int, on: Bool) {
        let reminders = on ? saved.filter { $0.minutes != minute } : saved + [Reminder(argument: "popup:\(minute)")!]
        calendarStore.edit(calendar, CalendarEdit(reminders: reminders))
    }
}
