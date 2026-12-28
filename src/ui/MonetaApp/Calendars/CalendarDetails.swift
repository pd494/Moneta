import Moneta
import SwiftUI

struct CalendarDetails: View {
    private let opened: CalendarListEntry
    @State private var name: String
    @State private var confirming = false
    @FocusState private var naming: Bool
    @Environment(\.dismiss) private var dismiss

    init(_ calendar: CalendarListEntry) {
        opened = calendar
        _name = State(initialValue: EventStore.label(calendar))
    }

    private var current: CalendarListEntry? { eventStore.loaded.calendars.first { $0.id == opened.id } }
    private var calendar: CalendarListEntry { current ?? opened }

    var body: some View {
        let removal = calendar.removal(for: calendarStore.me)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CalendarNameField(name: $name, tone: Tone(hex: calendar.backgroundColor), focused: $naming) { naming = false } trailing: {}
                if !calendar.owned { Caption("Only you see this name and color.") }
                CalendarColors(chosen: calendar.backgroundColor) { calendarStore.edit(calendar, CalendarEdit(color: $0)) }
                    .padding(.vertical, 10)
                NavigationLink { CalendarAlerts(opened: calendar) } label: {
                    PageLine(symbol: minutes.isEmpty ? "bell" : "bell.fill", text: alerts)
                }
                if let zone {
                    Line(symbol: "globe") { RowText(zone) }.accessibilityLabel("Time zone, \(zone)")
                }
                if calendar.owned {
                    NavigationLink { CalendarSharing(calendar: calendar) } label: { PageLine(symbol: "person.2", text: sharing) }
                } else {
                    Line(symbol: "eye") { RowText(access) }
                }
                if let removal {
                    HoldToDelete(
                        wide: .constant(true), verb: removal == .delete ? "delete" : "unsubscribe from",
                        name: "calendar", delete: remove) { confirming = true }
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
        .task { if calendar.owned { await calendarStore.loadSharing(of: opened.id) } }
        .onChange(of: naming) { _, typing in if !typing { rename() } }
        .onChange(of: EventStore.label(calendar)) { _, label in if !naming { name = label } }
        .onDisappear(perform: rename)
        .confirmationDialog(removal == .delete ? "Delete this calendar?" : "Unsubscribe from this calendar?", isPresented: $confirming, titleVisibility: .visible) {
            Button(removal == .delete ? "Delete" : "Unsubscribe", role: .destructive, action: remove)
        }
        .hotReload()
    }

    private var minutes: [Int] { EventForm.minutes(calendar.defaultReminders ?? []) }

    private var alerts: String {
        if minutes.isEmpty { return "No alerts" }
        return minutes.map(EventForm.reminderName).joined(separator: ", ") + (minutes.last! > 0 ? " before" : "")
    }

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
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.soft)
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
            TextField("", text: $name, prompt: Text("Calendar name").font(.allo(22, weight: 400)).foregroundStyle(Color.hint), axis: .vertical)
                .font(.allo(22, weight: 600))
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
            if current == nil, let chosen { swatch(chosen, "Custom color", on: true) }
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
                ForEach(Set(EventForm.quickReminders + minutes).sorted(), id: \.self) { minute in
                    let on = minutes.contains(minute)
                    Choice(title: EventForm.reminderText(minute), on: on, accent: Color.violet) { toggle(minute, on: on) }
                        .disabled(full && !on)
                        .opacity(full && !on ? 0.4 : 1)
                }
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
