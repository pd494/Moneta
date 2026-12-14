import SwiftUI

private let calendar = Calendar.current
private let weeks = -5000...5000

struct MonthView: View {
    private static let deepestZoom: CGFloat = 7 / 4
    private static let pill: CGFloat = 16
    private static let deepestPill: CGFloat = 32

    let selected: Date
    @Binding var shown: Date
    let open: (Date) -> Void
    @State private var position: ScrollPosition
    @State private var visibleWeeks: [Int] = []
    @State private var zoom: CGFloat = 1
    @State private var anchor: (zoom: CGFloat, week: Int, fraction: CGFloat, finger: CGFloat)?
    @State private var pinching = false
    @State private var offset: CGFloat = 0
    @State private var tops = RowTops()

    init(selected: Date, shown: Binding<Date>, open: @escaping (Date) -> Void) {
        self.selected = selected
        _shown = shown
        self.open = open
        _position = State(initialValue: ScrollPosition(id: page(containing: selected, step: 7) - 1, anchor: .top))
    }

    private var pill: CGFloat {
        Self.pill + (Self.deepestPill - Self.pill) * (zoom - 1) / (Self.deepestZoom - 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array("MTWTFSS".enumerated()), id: \.offset) { letter in
                    Text(String(letter.element))
                        .frame(maxWidth: .infinity)
                }
            }
            .font(.allo(11, weight: 600))
            .foregroundStyle(Color.muted)
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) { Color.cardInk.opacity(0.06).frame(height: 1) }
            GeometryReader { proxy in
                let shortest = (proxy.size.height + proxy.safeAreaInsets.bottom) / 7
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(weeks, id: \.self) { week in
                            WeekRow(week: week, height: shortest * zoom, pill: pill, open: open)
                                .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .scrollView).minY }) { top in
                                    tops.value[week] = top
                                    hold(week, at: top, row: shortest * zoom)
                                }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition($position)
                .scrollIndicators(.hidden)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { offset = $1 }
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { anchor = nil }
                }
                .onScrollTargetVisibilityChange(idType: Int.self) { ids in
                    visibleWeeks = ids
                    if let anchor, !ids.contains(anchor.week) {
                        position.scrollTo(id: anchor.week, anchor: .top)
                        return
                    }
                    guard let first = ids.min() else { return }
                    let thursday = days(of: first + ids.count / 3, step: 7)[3]
                    if !calendar.isDate(shown, equalTo: thursday, toGranularity: .month) { shown = thursday }
                }
                .highPriorityGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            let finger = value.startLocation.y
                            if !pinching {
                                pinching = true
                                anchor = rowTop(under: finger).map { (zoom, $0.0, (finger - $0.1) / (shortest * zoom), finger) }
                            }
                            guard let anchor else { return }
                            zoom = min(max(anchor.zoom * value.magnification, 1), Self.deepestZoom)
                        }
                        .onEnded { _ in pinching = false }
                )
                .onAppear { reveal(selected) }
                .onChange(of: selected) { reveal(selected) }
                .onChange(of: shown) { reveal(shown) }
            }
        }
        .hotReload()
    }

    private func rowTop(under finger: CGFloat) -> (Int, CGFloat)? {
        tops.value
            .filter { (visibleWeeks.contains($0.key) || visibleWeeks.contains($0.key + 1)) && $0.value <= finger }
            .max { $0.value < $1.value }
            .map { ($0.key, $0.value) }
    }

    private func hold(_ week: Int, at top: CGFloat, row: CGFloat) {
        guard let anchor, anchor.week == week else { return }
        let error = top - (anchor.finger - anchor.fraction * row)
        if abs(error) > 0.5 { position.scrollTo(y: offset + error) }
    }

    private func reveal(_ date: Date) {
        let target = page(containing: date, step: 7)
        guard !visibleWeeks.contains(target) else { return }
        anchor = (zoom, target - 1, 0, 0)
        position.scrollTo(id: target - 1, anchor: .top)
    }
}

private final class RowTops {
    var value: [Int: CGFloat] = [:]
}

private struct WeekRow: View {
    private static let mark: CGFloat = 17
    private static let gap: CGFloat = 2

    let week: Int
    let height: CGFloat
    let pill: CGFloat
    let open: (Date) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { weekday in
                cell(days(of: week, step: 7)[weekday])
                    .overlay(alignment: .leading) {
                        if weekday > 0 { Color.cardInk.opacity(0.06).frame(width: 1) }
                    }
            }
        }
        .frame(height: height)
        .overlay(alignment: .bottom) { Color.cardInk.opacity(0.06).frame(height: 1) }
        .hotReload()
    }

    private func cell(_ date: Date) -> some View {
        let events = sampleEvents(on: date)
        let fit = max(0, Int((height - Self.mark) / (pill + Self.gap)))
        let number = calendar.component(.day, from: date)
        return VStack(alignment: .leading, spacing: Self.gap) {
            HStack(spacing: 2) {
                if calendar.isDateInToday(date) {
                    Text("\(number)")
                        .foregroundStyle(.white)
                        .frame(width: Self.mark, height: Self.mark)
                        .background(Color.violet, in: .circle)
                        .padding(.leading, -3)
                } else if isFirstOfMonth(date) {
                    Text("1")
                        .foregroundStyle(Color.nowLine)
                        .frame(width: Self.mark, height: Self.mark)
                        .background(Color.firstDay, in: .circle)
                        .padding(.leading, -3)
                    if events.count <= fit {
                        Text(date.formatted(.dateTime.month(.abbreviated)))
                            .foregroundStyle(Color.nowLine)
                    }
                } else {
                    Text("\(number)")
                        .foregroundStyle(Color.cardInk)
                }
                Spacer(minLength: 0)
                if events.count > fit {
                    Text("+\(events.count - fit)")
                        .foregroundStyle(Color.muted)
                }
            }
            .font(.allo(11, weight: 600))
            .monospacedDigit()
            .lineLimit(1)
            .frame(height: Self.mark)
            .padding(.horizontal, 5)
            ForEach(events.prefix(fit), id: \.self) { event in
                EventPill(title: event.title, tone: event.tone, duration: event.duration)
                    .frame(height: pill)
            }
            .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .onTapGesture { open(date) }
    }
}
