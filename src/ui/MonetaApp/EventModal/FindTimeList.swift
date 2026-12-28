import Moneta
import SwiftUI

struct FindTimeRow: View {
    static let height: CGFloat = 48

    let busy: String?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Line(symbol: "calendar.badge.clock") {
                HStack(spacing: 8) {
                    Text("Find a time")
                        .font(.row)
                        .foregroundStyle(Color.hint)
                        .fixedSize()
                    Spacer(minLength: 0)
                    if let busy {
                        Text(busy)
                            .font(.allo(13, weight: 600))
                            .foregroundStyle(.red)
                            .truncationMode(.middle)
                            .transition(.opacity)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.soft)
                        .frame(width: 24)
                }
                .lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .animation(.easeOut(duration: 0.18), value: busy)
        .hotReload()
    }
}

struct FindTimeList: View {
    let guestTimes: GuestTimes
    let search: GuestTimes.Search?
    let times: EventStore.Sketch
    let accent: Color
    let name: (String) -> String
    let pick: (DateInterval) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let search {
                if let verdict = guestTimes.verdict(search, start: times.start, end: times.end, name: name) {
                    line(verdict.text, verdict.busy != nil ? .red : verdict.unknown != nil ? .muted : .free)
                } else if let unknown = guestTimes.unknown(search, name: name) {
                    line(unknown, .muted)
                }
                if let days = guestTimes.openings(search, start: times.start, end: times.end) {
                    ForEach(days, id: \.start, content: openings)
                    if days.isEmpty { note("No free time in working hours on these days") }
                }
                more(search)
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hotReload()
    }

    private func line(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.rowValue)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .padding(.bottom, 12)
    }

    private func openings(_ day: GuestAvailability.Day) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title(day.start))
                .font(.allo(13, weight: 600))
                .foregroundStyle(Color.muted)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)
            ForEach(day.times, id: \.self) { time in
                Choice(title: "\(EventForm.clock(time.start)) \u{2013} \(EventForm.clock(time.end))", last: time == day.times.last,
                       on: time.start == times.start && time.end == times.end, accent: accent) { pick(time) }
            }
        }
        .padding(.bottom, 14)
    }

    @ViewBuilder private func more(_ search: GuestTimes.Search) -> some View {
        if guestTimes.failed {
            note("Couldn't check the calendars")
            button("Try again", guestTimes.retry)
        } else if guestTimes.isPartial(search) {
            note("Checking calendars\u{2026}")
        } else if guestTimes.canLookFurther {
            button("More days", guestTimes.lookFurther)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.row)
            .foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .frame(minHeight: 34)
            .padding(.bottom, 10)
    }

    private func button(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).pill(accent) }
            .buttonStyle(PressStyle())
            .padding(.leading, 6)
    }

    private func title(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        return Calendar.current.isDateInTomorrow(day) ? "Tomorrow" : EventForm.day(day)
    }
}
