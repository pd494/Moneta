import Moneta
import SwiftUI

struct CalendarRow: View {
    @Binding var form: EventForm
    let entry: CalendarListEntry?
    let open: EventEditor.Panel?
    let editable: Bool
    let new: Bool
    let accent: Color
    let toggle: (EventEditor.Panel) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                picker
                if editable, !form.onPhone { swatch.padding(.top, 8).padding(.trailing, 30) }
            }
            if open == .color { colors.transition(.opacity) }
        }
        .clipped()
        .hotReload()
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { toggle(.calendar) } label: {
                Line(symbol: "calendar", tint: open == .calendar ? accent : .soft) {
                    HStack(spacing: 8) {
                        RowText(entry.map { EventStore.label($0) } ?? "Calendar", on: entry != nil).padding(.trailing, 40)
                        if editable { Chevron(open: open == .calendar, accent: accent) }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .allowsHitTesting(editable)
            if open == .calendar {
                VStack(spacing: 0) {
                    let choices = eventStore.writable.filter { new || $0.account == entry?.account }, phone = choices.filter { PhoneCalendars.has($0.id) }
                    ForEach(choices.filter { !PhoneCalendars.has($0.id) }, id: \.id, content: choice)
                    if !phone.isEmpty, form.guests.isEmpty || form.onPhone {
                        if phone.count < choices.count {
                            SectionTitle("On this iPhone").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.top, 10).padding(.bottom, 2)
                        }
                        ForEach(phone, id: \.id, content: choice)
                    }
                }
                .padding(.top, -8)
                .padding(.leading, 36)
                .padding(.bottom, 10)
            }
        }
        .clipped()
    }

    private func choice(_ calendar: CalendarListEntry) -> some View {
        Choice(title: EventStore.label(calendar), dot: Tone(hex: calendar.backgroundColor).faint, on: calendar.id == form.calendar, accent: accent) { choose(calendar) }
    }

    private func choose(_ calendar: CalendarListEntry) {
        if new {
            let defaults = calendar.defaultReminders ?? []
            if !PhoneCalendars.has(calendar.id), form.reminders == EventForm.minutes(form.savedReminders) { form.reminders = EventForm.minutes(defaults) }
            form.savedReminders = defaults
        }
        form.calendar = calendar.id
        form.color = nil
        if form.onPhone { (form.meet, form.kind) = (false, .default) }
        toggle(.calendar)
    }

    private var swatch: some View {
        let chosen = EventForm.color(form.color)
        return Button { toggle(.color) } label: {
            Circle()
                .fill(accent)
                .frame(width: 20, height: 20)
                .padding(3)
                .overlay { Circle().strokeBorder(accent.opacity(chosen == nil ? 0 : 0.5), lineWidth: 2) }
                .scaleEffect(chosen == nil ? 1 : 1.08)
                .frame(width: 44, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .sensoryFeedback(.selection, trigger: form.color)
        .accessibilityLabel("Event color, \(chosen?.name ?? "calendar color")")
        .accessibilityHint("Shows the event colors")
    }

    private var colors: some View {
        var ids: [String?] = [nil] + EventForm.choices.map(\.id)
        if !ids.contains(form.color) { ids.append(form.color) }
        return HStack(spacing: 0) {
            ForEach(ids, id: \.self, content: colorButton)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.chipFill, in: .capsule)
        .padding(.leading, 36)
        .padding(.trailing, 6)
        .padding(.bottom, 8)
    }

    private func colorButton(_ id: String?) -> some View {
        let fill = Tone(hex: EventForm.hex(id) ?? entry?.backgroundColor).faint
        let on = form.color == id
        return Button { form.color = id; toggle(.color) } label: {
            Circle().fill(fill).frame(width: 26, height: 26)
                .overlay { Circle().strokeBorder(Color.chipFill, lineWidth: on ? 3 : 0) }
                .overlay { Circle().strokeBorder(fill, lineWidth: on ? 1.5 : 0).padding(-2) }
                .frame(maxWidth: .infinity, minHeight: 34)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(EventForm.color(id)?.name ?? "Calendar color")
    }
}
