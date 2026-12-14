import SwiftUI

func week(of day: Date) -> [Date] {
    var calendar = Calendar.current
    calendar.firstWeekday = 2
    let monday = calendar.dateInterval(of: .weekOfYear, for: day)!.start
    return (0..<7).map { calendar.date(byAdding: .day, value: $0, to: monday)! }
}

func isFirstOfMonth(_ day: Date) -> Bool {
    Calendar.current.component(.day, from: day) == 1
}

let pages = -50_000...50_000
private let anchor = week(of: .now)[0]

func start(of page: Int, step: Int) -> Date {
    Calendar.current.date(byAdding: .day, value: page * step, to: anchor)!
}

func page(containing day: Date, step: Int) -> Int {
    let days = Calendar.current.dateComponents([.day], from: anchor, to: Calendar.current.startOfDay(for: day)).day!
    return Int((Double(days) / Double(step)).rounded(.down))
}

func days(of page: Int, step: Int) -> [Date] {
    (0..<step).map { Calendar.current.date(byAdding: .day, value: $0, to: start(of: page, step: step))! }
}

struct TimeGrid: View {
    static let edge: CGFloat = 16
    static let gutter: CGFloat = 56
    static let overhang: CGFloat = 4
    private static let opening = 7.5
    private static let deepestZoom: CGFloat = 3
    private static let label: CGFloat = 14
    private static let nowDot: CGFloat = 10
    private static let shortest: CGFloat = 16
    private static let cascade: CGFloat = 12
    private static let line = Color.cardInk.opacity(0.08)

    @Binding var selected: Date
    let step: Int
    var hour: CGFloat = 60
    var scrolled: (CGFloat) -> Void = { _ in }
    @State private var position = ScrollPosition(edge: .top)
    @State private var zoom: CGFloat = 1
    @State private var pinch: (zoom: CGFloat, time: CGFloat)?
    @State private var offset: CGFloat = 0
    @State private var viewport: CGFloat = 0

    private var scaled: CGFloat { hour * zoom }

    private var current: Binding<Int?> {
        Binding {
            page(containing: selected, step: step)
        } set: { shown in
            guard let shown else { return }
            let moved = (shown - page(containing: selected, step: step)) * step
            selected = Calendar.current.date(byAdding: .day, value: moved, to: selected)!
        }
    }

    var body: some View {
        ScrollView {
            ZStack(alignment: .topLeading) {
                ForEach(0...24, id: \.self) { index in
                    Rectangle()
                        .fill(Self.line)
                        .frame(height: 0.5)
                        .padding(.leading, Self.gutter)
                        .padding(.trailing, Self.edge)
                        .offset(y: CGFloat(index) * scaled)
                }
                ForEach(1..<24, id: \.self) { index in
                    Text("\(twelve(index)) \(index < 12 ? "AM" : "PM")")
                        .font(.allo(11, weight: 500))
                        .foregroundStyle(Color.muted)
                        .frame(height: Self.label)
                        .offset(x: Self.edge, y: CGFloat(index) * scaled - Self.label / 2)
                }
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(pages, id: \.self) { page in
                            HStack(spacing: 0) {
                                ForEach(Array(days(of: page, step: step).enumerated()), id: \.element) { index, day in
                                    column(day, divided: index > 0)
                                }
                            }
                            .padding(.leading, Self.overhang)
                            .containerRelativeFrame(.horizontal)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: current)
                .scrollIndicators(.hidden)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { scrolled($1) }
                .padding(.leading, Self.gutter - Self.overhang)
                .padding(.trailing, Self.edge)
            }
            .frame(height: 24 * scaled, alignment: .top)
            .padding(.vertical, Self.edge)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { offset = $1 }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { viewport = $0 }
        .highPriorityGesture(
            MagnifyGesture()
                .onChanged { value in
                    let finger = value.startLocation.y
                    let start = pinch ?? (zoom, (offset + finger - Self.edge) / scaled)
                    pinch = start
                    let fitsDay = (viewport - 2 * Self.edge) / (24 * hour)
                    zoom = min(max(start.zoom * value.magnification, fitsDay), Self.deepestZoom)
                    position.scrollTo(y: Self.edge + start.time * scaled - finger)
                }
                .onEnded { _ in pinch = nil }
        )
        .onAppear { position.scrollTo(y: Self.edge + Self.opening * hour) }
        .hotReload()
    }

    private func column(_ day: Date, divided: Bool) -> some View {
        let events = sampleEvents(on: day).sorted { ($0.start, -$0.length) < ($1.start, -$1.length) }
        let rows = events.reduce(into: [[CalendarEvent]]()) { rows, event in
            if let first = rows.last?.first, event.start - first.start < 0.5, first.start + first.length > event.start {
                rows[rows.count - 1].append(event)
            } else {
                rows.append([event])
            }
        }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                let depth = rows[..<index].filter { $0.contains { $0.start + $0.length > row[0].start } }.count
                HStack(alignment: .top, spacing: 2) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, event in
                        pill(event, raised: depth > 0)
                            .padding(.top, (event.start - row[0].start) * scaled)
                    }
                }
                .padding(.leading, CGFloat(depth) * Self.cascade)
                .offset(y: row[0].start * scaled + 1)
            }
        }
        .padding(.leading, divided ? 2 : 0)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .leading) {
            if divided { Rectangle().fill(Self.line).frame(width: 0.5) }
        }
        .overlay(alignment: .topLeading) { nowLine(day) }
    }

    private func pill(_ event: CalendarEvent, raised: Bool) -> some View {
        let height = max((min(event.start + event.length, 24) - event.start) * scaled - 2, Self.shortest)
        return EventPill(title: event.title, tone: event.tone, duration: event.duration)
            .frame(height: height)
            .overlay {
                if raised {
                    RoundedRectangle(cornerRadius: min(8, height / 4), style: .continuous).stroke(.white, lineWidth: 1)
                }
            }
    }

    private func nowLine(_ day: Date) -> some View {
        TimelineView(.everyMinute) { context in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: context.date)
            let y = (CGFloat(parts.hour!) + CGFloat(parts.minute!) / 60) * scaled
            if Calendar.current.isDate(day, inSameDayAs: context.date) {
                Rectangle()
                    .fill(Color.nowLine)
                    .frame(height: 2)
                    .overlay(alignment: .leading) {
                        Circle()
                            .fill(Color.nowLine)
                            .frame(width: Self.nowDot, height: Self.nowDot)
                            .offset(x: -Self.overhang)
                    }
                    .offset(y: y - 1)
            }
        }
        .allowsHitTesting(false)
    }
}
