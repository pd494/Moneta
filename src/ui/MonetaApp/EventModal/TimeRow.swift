import Moneta
import SwiftUI

struct TimeRow: View {
    private static let morning = 9
    private static let roomy: CGFloat = 1.25

    @Binding var times: EventStore.Sketch
    let zones: (start: TimeZone, end: TimeZone)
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
                            if times.allDay { range(size: 13, weekday: false) }
                        }
                        Spacer(minLength: 6)
                        if editable, !stacked { allDayToggle }
                    }
                    Text([detail, repeats].compactMap { $0 }.joined(separator: " \u{00B7} "))
                        .font(.text(13, weight: 600))
                        .foregroundStyle(Color.soft)
                        .fixedSize(horizontal: false, vertical: true)
                    if away {
                        Text(yourTime)
                            .font(.text(13, weight: 400, digits: true))
                            .foregroundStyle(Color.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if editable, stacked { allDayToggle.padding(.top, 6) }
                }
            }
            if editable, !times.allDay, away || panel != nil { zoneButton.transition(.opacity) }
            if let panel { wheel(panel) }
        }
        .clipped()
        .hotReload()
    }

    private var stacked: Bool { textSize.scale > Self.roomy }

    private func range(size: CGFloat, weekday: Bool = true) -> some View {
        HStack(spacing: 8) {
            timeButton(.start, times.allDay ? EventForm.day(times.start, weekday: weekday) : EventForm.clock(times.start, in: zones.start), size: size)
            if editable || !times.allDay || !oneDay {
                Image(systemName: "arrow.right").font(.symbol(12, weight: .bold)).foregroundStyle(Color.soft)
                timeButton(.end, times.allDay ? EventForm.day(times.lastDay, weekday: weekday) : EventForm.clock(times.end, in: zones.end), size: size)
            }
        }
    }

    private func timeButton(_ panel: EventEditor.Panel, _ value: String, size: CGFloat) -> some View {
        Button { toggle(panel) } label: {
            Text(value)
                .font(.text(size, weight: 600, digits: true))
                .foregroundStyle(open == panel ? accent : Color.cardInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(panel == .start ? "Starts" : "Ends")
        .accessibilityValue(value)
    }

    private var allDayToggle: some View {
        HStack(spacing: 6) {
            Text("All day").font(.text(12, weight: 400)).foregroundStyle(Color.muted).fixedSize().accessibilityHidden(true)
            Toggle("All day", isOn: Binding { times.allDay } set: { setAllDay($0) })
                .labelsHidden()
                .tint(accent)
                .scaleEffect(stacked ? 0.8 : 0.62)
                .frame(width: stacked ? 52 : 40, height: 24)
        }
        .sensoryFeedback(.selection, trigger: times.allDay)
    }

    private var zoneButton: some View {
        let name = switch open {
        case .start: ZoneSearch.Place(zones.start).city
        case .end: ZoneSearch.Place(zones.end).city
        default: zoneName
        }
        return Button { toggle(open == .end ? .endZone : .zone) } label: {
            ViewThatFits(in: .horizontal) {
                zonePill(name)
                zonePill("2 time zones")
            }
        }
        .buttonStyle(PressStyle())
        .padding(.leading, 42)
        .padding(.bottom, 10)
        .accessibilityLabel(open == .end ? "End time zone" : "Time zone")
        .accessibilityValue(name)
    }

    private func zonePill(_ name: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "globe").font(.symbol(12, weight: .bold))
            Text(name)
            Image(systemName: "chevron.right").font(.symbol(10, weight: .bold))
        }
        .pill(Color.muted, fill: Color.chipFill)
    }

    private func wheel(_ panel: EventEditor.Panel) -> some View {
        DatePicker("", selection: date(panel),
                   in: panel == .end ? times.start... : Date.distantPast...,
                   displayedComponents: times.allDay ? .date : [.date, .hourAndMinute])
            .datePickerStyle(.wheel)
            .labelsHidden()
            .environment(\.timeZone, times.allDay ? .current : panel == .start ? zones.start : zones.end)
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .clipped()
    }

    private func date(_ panel: EventEditor.Panel) -> Binding<Date> {
        Binding { panel == .start ? times.start : times.lastDay } set: { date in
            if panel == .start { times.move(to: date) } else { times.finish(at: date) }
        }
    }

    private var oneDay: Bool {
        times.allDay ? Calendar.current.isDate(times.start, inSameDayAs: times.lastDay) : startDay == endDay
    }

    private var startDay: String { EventForm.day(times.start, in: zones.start) }

    private var endDay: String { EventForm.day(times.end, in: zones.end) }

    private var away: Bool {
        !times.allDay && [(zones.start, times.start), (zones.end, times.end)].contains { zone, date in
            zone.secondsFromGMT(for: date) != TimeZone.current.secondsFromGMT(for: date)
        }
    }

    private var zoneName: String {
        let start = ZoneSearch.Place(zones.start).city, end = ZoneSearch.Place(zones.end).city
        return start == end ? start : "\(start) \u{2192} \(end)"
    }

    private var yourTime: String {
        let start = EventForm.day(times.start), end = EventForm.day(times.end)
        let from = (start == startDay ? "" : start + ", ") + EventForm.clock(times.start)
        let to = (end == start ? "" : end + ", ") + EventForm.clock(times.end)
        return "\(from) \u{2013} \(to) your time"
    }

    private var detail: String {
        if times.allDay {
            let count = Calendar.current.dateComponents([.day], from: times.start, to: times.end).day ?? 1
            return count == 1 ? "All day" : "\(count) days"
        }
        let days = oneDay ? startDay : startDay + " \u{2013} " + endDay
        let zone = away && !editable ? [zoneName + " time"] : []
        return ([days, EventForm.length(times.start, times.end)] + zone).joined(separator: " \u{00B7} ")
    }

    private func setAllDay(_ on: Bool) {
        let calendar = Calendar.current
        var changed = times
        changed.allDay = on
        if on {
            timedRange = (times.start, times.end)
            changed.start = calendar.startOfDay(for: times.start.keepingWallTime(from: zones.start, to: .current))
            changed.finish(at: (times.end - 1).keepingWallTime(from: zones.end, to: .current))
        } else if let timedRange, calendar.isDate(timedRange.start.keepingWallTime(from: zones.start, to: .current), inSameDayAs: times.start) {
            (changed.start, changed.end) = timedRange
        } else {
            changed.start = calendar.date(bySettingHour: Self.morning, minute: 0, second: 0, of: times.start)!.keepingWallTime(from: .current, to: zones.start)
            changed.end = changed.start + preferences.eventLength
        }
        times = changed
    }
}
