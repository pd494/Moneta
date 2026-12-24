import SwiftUI

struct TimeRow: View {
    private static let morning = 9

    @Binding var times: EventStore.Sketch
    let open: EventEditor.Panel?
    let editable: Bool
    let accent: Color
    let repeats: String?
    let toggle: (EventEditor.Panel) -> Void
    @State private var timedRange: (start: Date, end: Date)?

    var body: some View {
        let panel = open == .start || open == .end ? open : nil
        VStack(alignment: .leading, spacing: 0) {
            Line(symbol: "clock", tint: panel == nil ? .soft : accent, tap: { toggle(panel ?? .start) }) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            range(size: times.allDay ? 16 : 19)
                            range(size: times.allDay ? 13 : 16)
                        }
                        Spacer(minLength: 6)
                        if editable { allDayToggle }
                    }
                    Text([detail, repeats].compactMap { $0 }.joined(separator: " \u{00B7} "))
                        .font(.allo(13, weight: 600))
                        .foregroundStyle(Color.soft)
                        .lineLimit(1)
                }
            }
            if let panel { wheel(panel) }
        }
        .clipped()
        .hotReload()
    }

    private func range(size: CGFloat) -> some View {
        HStack(spacing: 8) {
            timeButton(.start, times.allDay ? EventForm.day(times.start) : EventForm.clock(times.start), size: size)
            if editable || !times.allDay || !oneDay {
                Image(systemName: "arrow.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.hint)
                timeButton(.end, times.allDay ? EventForm.day(times.lastDay) : EventForm.clock(times.end), size: size)
            }
        }
    }

    private func timeButton(_ panel: EventEditor.Panel, _ value: String, size: CGFloat) -> some View {
        Button { toggle(panel) } label: {
            Text(value)
                .font(.allo(size, weight: 600, digits: true))
                .foregroundStyle(open == panel ? accent : Color.cardInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }

    private var allDayToggle: some View {
        HStack(spacing: 6) {
            Text("All day").font(.allo(12, weight: 400)).foregroundStyle(Color.muted).fixedSize().accessibilityHidden(true)
            Toggle("All day", isOn: Binding { times.allDay } set: { setAllDay($0) })
                .labelsHidden()
                .tint(accent)
                .scaleEffect(0.62)
                .frame(width: 40, height: 24)
        }
        .sensoryFeedback(.selection, trigger: times.allDay)
    }

    private func wheel(_ panel: EventEditor.Panel) -> some View {
        DatePicker("", selection: date(panel),
                   in: panel == .end ? times.start... : Date.distantPast...,
                   displayedComponents: times.allDay ? .date : [.date, .hourAndMinute])
            .datePickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .clipped()
    }

    private func date(_ panel: EventEditor.Panel) -> Binding<Date> {
        Binding { panel == .start ? times.start : times.lastDay } set: { date in
            if panel == .start { times.move(to: date) } else { times.finish(at: date) }
        }
    }

    private var oneDay: Bool { Calendar.current.isDate(times.start, inSameDayAs: times.lastDay) }

    private var detail: String {
        if times.allDay {
            let count = Calendar.current.dateComponents([.day], from: times.start, to: times.end).day ?? 1
            return count == 1 ? "All day" : "\(count) days"
        }
        let days = oneDay ? EventForm.day(times.start) : EventForm.day(times.start) + " \u{2013} " + EventForm.day(times.end)
        return days + " \u{00B7} " + EventForm.length(times.start, times.end)
    }

    private func setAllDay(_ on: Bool) {
        let calendar = Calendar.current
        var changed = times
        changed.allDay = on
        if on {
            timedRange = (times.start, times.end)
            changed.start = calendar.startOfDay(for: times.start)
            changed.finish(at: times.end - 1)
        } else if let timedRange, calendar.isDate(timedRange.start, inSameDayAs: times.start) {
            (changed.start, changed.end) = timedRange
        } else {
            changed.start = calendar.date(bySettingHour: Self.morning, minute: 0, second: 0, of: times.start)!
            changed.end = changed.start + 3600
        }
        times = changed
    }
}

extension EventStore.Sketch {
    var lastDay: Date { allDay ? Calendar.current.date(byAdding: .day, value: -1, to: end)! : end }

    mutating func move(to date: Date) {
        let calendar = Calendar.current
        let moved = allDay ? calendar.startOfDay(for: date) : date
        let length = calendar.dateComponents(allDay ? [.day] : [.second], from: start, to: end)
        end = calendar.date(byAdding: length, to: moved)!
        start = moved
    }

    mutating func finish(at date: Date) {
        guard allDay else { return end = date > start ? date : start + 900 }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day!
        end = calendar.date(byAdding: .day, value: max(days, 0) + 1, to: start)!
    }
}
