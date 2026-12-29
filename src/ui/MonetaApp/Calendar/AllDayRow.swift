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
            .sorted { ($0.first, $1.last, $0.event.title, $0.event.id) < ($1.first, $0.last, $1.event.title, $1.event.id) }
        var ends: [Int] = []
        return spans.map { ($0.event, $0.first, $0.last, pack($0.first, $0.last + 1, into: &ends)) }
    }

    static func laneCount(_ bars: [Bar]) -> Int {
        (bars.map(\.lane).max() ?? -1) + 1
    }

    static func folds(_ bars: [Bar]) -> Bool { laneCount(bars) > collapsedLanes }

    static func height(_ bars: [Bar], lane: CGFloat, gap: CGFloat = 2, collapsed: Bool, less: Bool) -> CGFloat {
        let count = laneCount(bars)
        let lanes = collapsed ? min(collapsedLanes, count) : count
        let more = less || collapsed && count > collapsedLanes
        return max(0, CGFloat(lanes) * (lane + gap) - gap + (more ? lane + gap : 0))
    }

    static func pack<T: Comparable>(_ start: T, _ end: T, into ends: inout [T]) -> Int {
        let lane = ends.firstIndex { $0 <= start } ?? ends.count
        if lane == ends.count { ends.append(end) } else { ends[lane] = end }
        return lane
    }

    static let collapsedLanes = 2

    let bars: [Bar]
    let width: CGFloat
    var height: CGFloat = 20
    var gap: CGFloat = 2
    var collapsed = false
    var less = false
    var toggle: () -> Void = {}
    var narrow = false

    var body: some View {
        let hidden = collapsed ? hiddenCounts : []
        let lanes = collapsed ? min(Self.collapsedLanes, Self.laneCount(bars)) : Self.laneCount(bars)
        let top = CGFloat(lanes) * (height + gap)
        ZStack(alignment: .topLeading) {
            ForEach(bars.filter { (!collapsed || $0.lane < Self.collapsedLanes) && $0.event.key != eventStore.lifted?.key }, id: \.event.key) { bar in
                EventBlock(event: bar.event, chip: true,
                           size: CGSize(width: width * CGFloat(bar.last - bar.first + 1) - 2 * gap, height: height))
                    .fadesWhenOver(bar.event)
                    .offset(x: width * CGFloat(bar.first) + gap, y: CGFloat(bar.lane) * (height + gap))
                    .transition(.opacity)
                    .onTapGesture { eventStore.open(bar.event) }
                    .speaks(bar.event)
            }
            ForEach(Array(hidden.enumerated()), id: \.offset) { day, count in
                if count > 0 {
                    pill(narrow ? "+\(count)" : "+\(count) more", label: "Show \(count) more all-day event\(count == 1 ? "" : "s")")
                        .offset(x: width * CGFloat(day) + gap, y: top)
                }
            }
            if less {
                pill("Show less", label: "Show fewer all-day events")
                    .offset(x: gap, y: top)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: Self.height(bars, lane: height, gap: gap, collapsed: collapsed, less: less), alignment: .top)
        .clipped()
        .hotReload()
    }

    private func pill(_ text: String, label: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: EventPill.radius(height), style: .continuous)
        return Button(action: toggle) {
            Text(text)
                .font(.allo(narrow ? EventPill.narrowPoints : 12, weight: narrow ? 700 : 600))
                .monospacedDigit()
                .foregroundStyle(Color.chipInk)
                .lineLimit(1)
                .padding(.leading, EventPill.lead(width - 2 * gap))
                .frame(width: max(0, width - 2 * gap), height: height, alignment: .leading)
                .background(Color.moreFill, in: shape)
                .contentShape(.rect)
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
