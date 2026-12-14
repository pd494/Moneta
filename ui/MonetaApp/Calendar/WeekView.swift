import SwiftUI

struct WeekView: View {
    private static let step = 7

    @Binding var selected: Date
    @State private var labels = ScrollPosition(idType: Int.self)

    var body: some View {
        VStack(spacing: 0) {
            header
            TimeGrid(selected: $selected, step: Self.step, hour: 48, scrolled: { labels.scrollTo(x: $0) })
        }
        .hotReload()
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text(TimeZone.current.abbreviation() ?? "")
                .font(.allo(10, weight: 600))
                .foregroundStyle(Color.muted)
                .padding(.leading, TimeGrid.edge)
                .frame(width: TimeGrid.gutter - TimeGrid.overhang, alignment: .leading)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(pages, id: \.self) { page in
                        HStack(spacing: 0) {
                            ForEach(days(of: page, step: Self.step), id: \.self, content: label)
                        }
                        .padding(.leading, TimeGrid.overhang)
                        .containerRelativeFrame(.horizontal)
                    }
                }
            }
            .scrollPosition($labels)
            .scrollDisabled(true)
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.trailing, TimeGrid.edge)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.cardInk.opacity(0.08)).frame(height: 0.5)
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
        }
        .frame(maxWidth: .infinity)
    }
}
