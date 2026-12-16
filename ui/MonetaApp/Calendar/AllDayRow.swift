import SwiftUI

struct AllDayRow: View {
    typealias Bar = (event: CalendarEvent, first: Int, last: Int, lane: Int)

    static func bars(_ events: [CalendarEvent], across days: [Date]) -> [Bar] {
        var seen = Set<CalendarEvent>()
        let spans = events
            .filter { $0.inAllDayRow && seen.insert($0).inserted }
            .compactMap { event -> (event: CalendarEvent, first: Int, last: Int)? in
                guard let first = days.firstIndex(where: event.overlaps), let last = days.lastIndex(where: event.overlaps) else { return nil }
                return (event: event, first: first, last: last)
            }
            .sorted { ($0.first, $1.last) < ($1.first, $0.last) }
        var ends: [Int] = []
        return spans.map { ($0.event, $0.first, $0.last, pack($0.first, $0.last + 1, into: &ends)) }
    }

    static func laneCount(_ bars: [Bar]) -> Int {
        (bars.map(\.lane).max() ?? -1) + 1
    }

    static func pack<T: Comparable>(_ start: T, _ end: T, into ends: inout [T]) -> Int {
        let lane = ends.firstIndex { $0 <= start } ?? ends.count
        if lane == ends.count { ends.append(end) } else { ends[lane] = end }
        return lane
    }

    static let collapsedLanes = 2
    private static let tapHeight: CGFloat = 44
    static let moreHeight: CGFloat = 16

    let bars: [Bar]
    let width: CGFloat
    var height: CGFloat = 20
    var gap: CGFloat = 2
    var collapsed = false
    var less = false
    var toggle: () -> Void = {}
    var more: (Int) -> Void = { _ in }
    var centered = false

    var body: some View {
        let hidden = collapsed ? hiddenCounts : []
        let lanes = collapsed ? min(Self.collapsedLanes, Self.laneCount(bars)) : Self.laneCount(bars)
        let top = CGFloat(lanes) * (height + gap)
        ZStack(alignment: .topLeading) {
            ForEach(bars.filter { (!collapsed || $0.lane < Self.collapsedLanes) && $0.event != eventStore.lifted }, id: \.event) { bar in
                EventPill(title: bar.event.label, tone: bar.event.tone, declined: bar.event.declined, chip: true,
                          size: CGSize(width: width * CGFloat(bar.last - bar.first + 1) - 2 * gap, height: height))
                    .offset(x: width * CGFloat(bar.first) + gap, y: CGFloat(bar.lane) * (height + gap))
                    .transition(.opacity)
                    .onTapGesture { eventStore.open(bar.event) }
            }
            ForEach(Array(hidden.enumerated()), id: \.offset) { day, count in
                if count > 0 {
                    link(centered ? "+\(count)" : "+\(count) more", label: "Show \(count) more all-day events") { more(day) }
                        .offset(x: width * CGFloat(day), y: top - gap)
                }
            }
            if less {
                link("Show less", label: "Show fewer all-day events", action: toggle)
                    .offset(y: top - gap)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: max(0, top - gap + (less || hidden.contains { $0 > 0 } ? Self.moreHeight : 0)), alignment: .top)
        .clipped()
        .hotReload()
    }

    private func link(_ text: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.allo(11, weight: 600))
                .monospacedDigit()
                .foregroundStyle(Color.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, gap + 4)
                .frame(width: width, height: Self.moreHeight, alignment: centered ? .center : .leading)
                .padding(.vertical, (Self.tapHeight - Self.moreHeight) / 2)
                .contentShape(.rect)
                .padding(.vertical, -(Self.tapHeight - Self.moreHeight) / 2)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
        .transition(.opacity)
    }

    private var hiddenCounts: [Int] {
        let days = (bars.map(\.last).max() ?? -1) + 1
        return (0..<days).map { day in bars.count { $0.lane >= Self.collapsedLanes && $0.first <= day && day <= $0.last } }
    }
}
