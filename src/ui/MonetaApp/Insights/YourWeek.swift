import Moneta
import SwiftUI

private func hourText(_ hours: Double) -> String {
    let minutes = Int((hours * 60).rounded())
    if minutes < 60 { return "\(minutes) min" }
    return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
}

struct YourWeek: View {
    @State private var shown: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(day: Date) {
        _shown = State(initialValue: page(containing: day, step: 7))
    }

    private var current: Int { page(containing: .now, step: 7) }
    private var week: Int { shown ?? current }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(window(around: week), id: \.self) { week in
                        WeekSummary(week: week, current: current)
                            .containerRelativeFrame(.horizontal)
                            .accessibilityHidden(week != self.week)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $shown)
            .scrollIndicators(.hidden)
        }
        .background(.white)
        .sensoryFeedback(.selection, trigger: week)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .environment(\.colorScheme, .light)
        .hotReload()
    }

    private var header: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your week").font(.allo(13, weight: 600)).foregroundStyle(Color.muted)
                Text(range).font(.allo(21, weight: 600)).foregroundStyle(Color.cardInk).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            arrow("chevron.left", "Previous week", by: -1)
            arrow("chevron.right", "Next week", by: 1)
        }
        .padding(.leading, 24)
        .padding(.trailing, 12)
        .padding(.top, 24)
        .padding(.bottom, 8)
    }

    private var range: String {
        let days = days(of: week, step: 7)
        let style = Date.IntervalFormatStyle.interval.month(.abbreviated).day()
        let thisYear = Calendar.current.isDate(days[6], equalTo: .now, toGranularity: .year)
        return (days[0]..<days[6]).formatted(thisYear ? style : style.year())
    }

    private func arrow(_ symbol: String, _ label: String, by weeks: Int) -> some View {
        Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.35)) { shown = week + weeks } } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.chipInk)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

private struct WeekSummary: View {
    private static let mostSlices = 6

    let week: Int
    let current: Int

    var body: some View {
        let days = days(of: week, step: 7)
        let drawn = eventStore.drawn
        let mine = Set(eventStore.loaded.calendars.filter(\.owned).map(\.id))
        let insights = WeekInsights(drawn.occurrences, days: days, calendar: .current, calendars: mine)
        ScrollView {
            if insights.slices.isEmpty {
                Text("A quiet week. Nothing planned.")
                    .font(.allo(17, weight: 600))
                    .foregroundStyle(Color.muted)
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                VStack(alignment: .leading, spacing: 32) {
                    headline(insights)
                    WeekColors(parts: parts(of: insights.slices))
                    if insights.meetingHours > 0 { MeetingDays(days: days, hours: insights.meetingHoursByDay) }
                    if insights.meetingHours + insights.focusHours > 0 { figures(insights) }
                    if !insights.people.isEmpty { people(insights.people) }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .hotReload()
    }

    private func headline(_ insights: WeekInsights) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(insights.meetingHours > 0 ? hourText(insights.meetingHours) : "No meetings")
                .font(.allo(44, weight: 700))
                .foregroundStyle(Color.cardInk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if insights.meetingHours > 0 {
                Text("in meetings").font(.allo(17, weight: 600)).foregroundStyle(Color.cardInk)
            }
            if insights.meetingHours + insights.previousMeetingHours > 0 {
                Text(comparison(insights)).font(.row).foregroundStyle(Color.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func comparison(_ insights: WeekInsights) -> String {
        let before = week == current ? "last week" : "the week before"
        let change = insights.meetingHours - insights.previousMeetingHours
        if abs(change) < 1.0 / 120 { return "Same as \(before)" }
        return "\(hourText(abs(change))) \(change < 0 ? "less" : "more") than \(before)"
    }

    private func parts(of slices: [WeekInsights.Slice]) -> [WeekColors.Part] {
        let named = slices.count > Self.mostSlices ? Array(slices.prefix(Self.mostSlices - 1)) : slices
        let other = slices.dropFirst(named.count).reduce(0) { $0 + $1.hours }
        let parts = named.map { slice in
            let calendar = eventStore.loaded.calendars.first { $0.id == slice.calendar }
            let color = slice.color ?? EventForm.hex(slice.colorId) ?? calendar?.backgroundColor
            let name = slice.colorId.map { Self.colorNames[$0] ?? "Another color" } ?? calendar.map(EventStore.label) ?? "Calendar"
            return WeekColors.Part(id: slice.id, name: name, color: Tone(hex: color).faint, hours: slice.hours)
        }
        return other > 0 ? parts + [WeekColors.Part(id: "other", name: "Other", color: .rowOff, hours: other)] : parts
    }

    private static let colorNames = [
        "1": "Lavender", "2": "Sage", "3": "Grape", "4": "Flamingo", "5": "Banana", "6": "Tangerine",
        "7": "Peacock", "8": "Graphite", "9": "Blueberry", "10": "Basil", "11": "Tomato",
    ]

    private func figures(_ insights: WeekInsights) -> some View {
        HStack(alignment: .top, spacing: 12) {
            figure("Focus time", insights.focusHours)
            figure("One-on-one", insights.oneOnOneHours)
            figure("Group", insights.groupHours)
        }
    }

    private func figure(_ name: String, _ hours: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hours > 0 ? hourText(hours) : "None")
                .font(.allo(17, weight: 600))
                .foregroundStyle(hours > 0 ? Color.cardInk : Color.hint)
            Text(name).font(.allo(13, weight: 400)).foregroundStyle(Color.muted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func people(_ people: [(email: String, hours: Double)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("People")
            ForEach(people, id: \.email) { person in
                let guest = guest(person.email)
                WeekRow(name: contactBook.name(of: guest), hours: person.hours) { Face(guest: guest, size: 28) }
            }
        }
    }

    private func guest(_ email: String) -> EventForm.Guest {
        let name = eventStore.loaded.events.lazy.compactMap { event in
            event.attendees?.first { $0.email.lowercased() == email }?.displayName
        }.first
        return EventForm.Guest(email: email, name: name ?? email)
    }
}

private struct WeekRow<Leading: View>: View {
    let name: String
    let hours: Double
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack(spacing: 12) {
            leading
            Text(name).font(.row).foregroundStyle(Color.cardInk).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            Text(hourText(hours)).font(.allo(15, weight: 600, digits: true)).foregroundStyle(Color.cardInk).fixedSize()
        }
        .accessibilityElement(children: .combine)
        .hotReload()
    }
}

private struct WeekColors: View {
    struct Part: Identifiable {
        let id: String
        let name: String
        let color: Color
        let hours: Double
    }

    private static let gap: CGFloat = 2
    private static let thinnest: CGFloat = 4

    let parts: [Part]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Your time")
            GeometryReader { space in
                let room = space.size.width - (Self.gap + Self.thinnest) * CGFloat(parts.count) + Self.gap
                let total = parts.reduce(0) { $0 + $1.hours }
                HStack(spacing: Self.gap) {
                    ForEach(parts) { part in
                        Rectangle().fill(part.color).frame(width: Self.thinnest + max(0, room) * CGFloat(part.hours / total))
                    }
                }
            }
            .frame(height: 16)
            .clipShape(.rect(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
            ForEach(parts) { part in
                WeekRow(name: part.name, hours: part.hours) { Circle().fill(part.color).frame(width: 10, height: 10) }
            }
        }
        .hotReload()
    }
}

private struct MeetingDays: View {
    private static let tallest: CGFloat = 64

    let days: [Date]
    let hours: [Double]
    @State private var picked: Int?

    var body: some View {
        let most = hours.max() ?? 0
        let labeled = picked ?? hours.firstIndex(of: most)
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Meetings by day")
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(days.indices, id: \.self) { index in
                    bar(index, most: most, labeled: index == labeled)
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: labeled)
        .sensoryFeedback(.selection, trigger: picked)
        .hotReload()
    }

    private func bar(_ index: Int, most: Double, labeled: Bool) -> some View {
        let day = days[index], today = Calendar.current.isDateInToday(day)
        return Button { picked = index } label: {
            VStack(spacing: 6) {
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                    .fill(hours[index] > 0 ? Color.violet.opacity(labeled ? 1 : 0.45) : Color.gridLine)
                    .frame(width: 18, height: hours[index] > 0 ? max(4, Self.tallest * CGFloat(hours[index] / most)) : 2)
                    .overlay(alignment: .top) {
                        if labeled {
                            Text(hours[index] > 0 ? hourText(hours[index]) : "None")
                                .font(.allo(12, weight: 600, digits: true))
                                .foregroundStyle(Color.cardInk)
                                .fixedSize()
                                .offset(y: -18)
                        }
                    }
                Text(day.formatted(.dateTime.weekday(.narrow)))
                    .font(.allo(12, weight: today ? 700 : 600))
                    .foregroundStyle(today ? Color.violet : Color.muted)
            }
            .frame(maxWidth: .infinity, minHeight: Self.tallest + 40, alignment: .bottom)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide)))
        .accessibilityValue(hours[index] > 0 ? hourText(hours[index]) : "No meetings")
    }
}
