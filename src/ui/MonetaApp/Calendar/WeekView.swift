import SwiftUI

struct WeekView: View {
    @Binding var selected: Date
    let step: Int
    let clearance: CGFloat
    @State private var offset = ScrollOffset()

    var body: some View {
        VStack(spacing: 0) {
            header
            TimeGrid(selected: $selected, step: step, clearance: clearance, scrolled: { offset.x = $0 })
        }
        .hotReload()
    }

    private var header: some View {
        HStack(spacing: 0) {
            ZoneLabel(day: selected).frame(width: TimeGrid.rail - TimeGrid.overhang, alignment: .leading)
            DayLabels(pages: window(around: page(containing: selected, step: step), step: step), step: step, offset: offset)
        }
    }
}

struct ZoneLabel: View {
    private static let drop: CGFloat = 4.5

    let day: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(TimeZone.current.abbreviation(for: day) ?? "")
            if let second = preferences.secondZone { Text(second.abbreviation(for: day) ?? "") }
            if preferences.saved.weekNumbers { Text("W\(eventStore.weekStart.number(of: day))") }
        }
        .font(.allo(10, weight: 600))
        .foregroundStyle(Color.muted)
        .offset(y: Self.drop)
        .lineLimit(1)
        .padding(.leading, TimeGrid.edge)
        .hotReload()
    }
}

@Observable final class ScrollOffset {
    var x: CGFloat = 0
}

private struct DayLabels: View {
    let pages: ClosedRange<Int>
    let step: Int
    let offset: ScrollOffset
    @State private var position = ScrollPosition(idType: Int.self)

    var body: some View {
        ScrollView(.horizontal) {
            DayLabelPages(pages: pages, step: step)
        }
        .scrollPosition($position)
        .scrollDisabled(true)
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: offset.x) { position.scrollTo(x: $1) }
    }
}

private struct DayLabelPages: View {
    let pages: ClosedRange<Int>
    let step: Int

    var body: some View {
        LazyHStack(alignment: .top, spacing: 0) {
            ForEach(pages, id: \.self) { page in
                HStack(spacing: 0) {
                    ForEach(columns(of: page, step: step), id: \.self, content: label)
                }
                .padding(.leading, TimeGrid.overhang)
                .containerRelativeFrame(.horizontal)
            }
        }
    }

    private func label(_ day: Date) -> some View {
        let today = Calendar.current.isDateInToday(day)
        let first = !today && isFirstOfMonth(day)
        return VStack(spacing: 2) {
            Text(day.formatted(.dateTime.weekday(.abbreviated)))
                .font(.allo(11, weight: 600))
                .foregroundStyle(Color.muted)
            Text(day.formatted(.dateTime.day()))
                .font(.allo(15, weight: today ? 700 : 600))
                .monospacedDigit()
                .foregroundStyle(today ? .white : first ? Color.nowLine : Color.cardInk)
                .frame(width: 28, height: 28)
                .background(today ? Color.violet : first ? Color.firstDay : .clear, in: .circle)
            if let other = preferences.saved.otherCalendar.day(of: day) { Text(other).font(.allo(10, weight: 500)).foregroundStyle(Color.muted) }
        }
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) { Rectangle().fill(Color.gridLine).frame(width: TimeGrid.line) }
    }
}
