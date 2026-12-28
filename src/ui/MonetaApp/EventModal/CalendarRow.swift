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
                if editable { swatch.padding(.top, 8).padding(.trailing, 30) }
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
                        RowText(entry.map(EventStore.label) ?? "Calendar", on: entry != nil).padding(.trailing, 40)
                        if editable { Chevron(open: open == .calendar, accent: accent).frame(width: 24, height: 24) }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .allowsHitTesting(editable)
            if open == .calendar {
                VStack(spacing: 0) {
                    ForEach(eventStore.writable.filter { new || $0.account == entry?.account }, id: \.id) { calendar in
                        Choice(title: EventStore.label(calendar), dot: Tone(hex: calendar.backgroundColor).faint, on: calendar.id == form.calendar, accent: accent) {
                            choose(calendar)
                        }
                    }
                }
                .padding(.top, -8)
                .padding(.leading, 36)
                .padding(.trailing, 6)
                .padding(.bottom, 10)
            }
        }
        .clipped()
    }

    private func choose(_ calendar: CalendarListEntry) {
        if new {
            let defaults = calendar.defaultReminders ?? []
            if form.reminders == EventForm.minutes(form.savedReminders) { form.reminders = EventForm.minutes(defaults) }
            form.savedReminders = defaults
        }
        form.calendar = calendar.id
        form.color = nil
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach([nil] + EventForm.colors.map(\.id), id: \.self, content: colorButton)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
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
                .frame(width: 34, height: 34)
                .contentShape(.circle)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(EventForm.color(id)?.name ?? "Calendar color")
    }
}
