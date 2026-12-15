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

func window(around page: Int) -> ClosedRange<Int> {
    let block = Int((Double(page) / 100).rounded(.down)) * 100
    return block - 100...block + 200
}

private var anchor: Date { Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1))! }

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
    static let overhang: CGFloat = 4
    static let line: CGFloat = 1
    private static let hour: CGFloat = 64
    private static let zooms: ClosedRange<CGFloat> = 0.5...1
    private static let opening = 7.5
    private static let label: CGFloat = 14

    static func gutter(_ step: Int) -> CGFloat { step == 1 ? 58 : 67 }
    static func inset(_ step: Int) -> CGFloat { step == 1 ? 6 : 2 }
    static func trail(_ step: Int) -> CGFloat { step == 1 ? 8 : 0 }

    @Binding var selected: Date
    let step: Int
    var scrolled: (CGFloat) -> Void = { _ in }
    var focus: Double?
    var open: (Date, Double?) -> Void = { _, _ in }
    @State private var position = ScrollPosition(edge: .top)
    @State private var zoom: CGFloat = 1
    @State private var pinch: (zoom: CGFloat, time: CGFloat)?
    @State private var offset: CGFloat = 0
    @State private var viewport = CGSize.zero
    @State private var allDayOpen = false

    private var scaled: CGFloat { Self.hour * zoom }
    private var single: Bool { step == 1 }
    private var gutter: CGFloat { Self.gutter(step) }

    private func settle(finger: CGFloat) {
        guard let start = pinch else { return }
        pinch = nil
        let target = min(max(zoom, Self.zooms.lowerBound), Self.zooms.upperBound)
        guard target != zoom else { return }
        Spring(from: zoom, velocity: 0, to: target, start: .now, response: 0.35, damping: 1).run { value in
            guard pinch == nil else { return false }
            zoom = value
            position.scrollTo(y: Self.edge + start.time * scaled - finger)
            return true
        }
    }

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
        let dates = days(of: page(containing: selected, step: step), step: step)
        let allDay = AllDayRow.bars(dates.flatMap(eventStore.events), across: dates)
        VStack(spacing: 0) {
            if !allDay.isEmpty { allDayRow(allDay, dates: dates) }
            grid
        }
        .hotReload()
    }

    private func allDayRow(_ bars: [AllDayRow.Bar], dates: [Date]) -> some View {
        let folds = AllDayRow.laneCount(bars) > AllDayRow.collapsedLanes
        let toggle = { withAnimation(.spring(duration: 0.3, bounce: 0.15)) { allDayOpen.toggle() } }
        let lane: CGFloat = single ? 28 : 26
        let start: CGFloat = single ? 14 : gutter
        let end: CGFloat = single ? 14 : Self.trail(step)
        return HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: start, height: lane).overlay(alignment: .trailing) {
                if folds && !single {
                    Button(action: toggle) {
                        VStack(spacing: -1) {
                            Image(systemName: allDayOpen ? "chevron.down" : "chevron.up")
                            Image(systemName: allDayOpen ? "chevron.up" : "chevron.down")
                        }
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color.muted)
                        .frame(width: 44, height: lane)
                        .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(allDayOpen ? "Hide all-day events" : "Show all-day events")
                }
            }
            AllDayRow(bars: bars, width: (viewport.width - start - end) / CGFloat(step), height: lane,
                      collapsed: folds && !allDayOpen, less: folds && allDayOpen && single, toggle: toggle,
                      more: { day in if single { toggle() } else { open(dates[day], nil) } }, centered: !single)
        }
        .padding(.top, 2)
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.gridLine).frame(height: Self.line) }
        .background {
            if !single {
                HStack(spacing: 0) {
                    ForEach(0..<step, id: \.self) { _ in
                        Rectangle().fill(Color.gridLine).frame(width: Self.line).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.leading, gutter)
            }
        }
    }

    private var grid: some View {
        ScrollView {
            ZStack(alignment: .topLeading) {
                ForEach(0...24, id: \.self) { index in
                    Rectangle()
                        .fill(Color.gridLine)
                        .frame(height: Self.line)
                        .padding(.leading, gutter)
                        .offset(y: CGFloat(index) * scaled - Self.line / 2)
                }
                ForEach(1..<24, id: \.self) { index in
                    Text("\(twelve(index)) \(index < 12 ? "AM" : "PM")")
                        .font(.allo(11.5, weight: 600))
                        .foregroundStyle(Color.muted)
                        .frame(height: Self.label)
                        .offset(x: Self.edge, y: CGFloat(index) * scaled - Self.label / 2)
                }
                ScrollView(.horizontal) {
                    GridPages(pages: window(around: page(containing: selected, step: step)), step: step, scaled: scaled, open: open)
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: current)
                .scrollIndicators(.hidden)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { scrolled($1) }
                .padding(.leading, gutter - Self.overhang)
                .padding(.trailing, Self.trail(step))
            }
            .frame(height: 24 * scaled, alignment: .top)
            .padding(.vertical, Self.edge)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { offset = $1 }
        .onGeometryChange(for: CGSize.self, of: \.size) { viewport = $0 }
        .highPriorityGesture(
            MagnifyGesture()
                .onChanged { value in
                    let finger = value.startLocation.y
                    let start = pinch ?? (zoom, (offset + finger - Self.edge) / scaled)
                    pinch = start
                    zoom = Spring.rubberBand(start.zoom * value.magnification, in: Self.zooms)
                    position.scrollTo(y: Self.edge + start.time * scaled - finger)
                }
                .onEnded { value in settle(finger: value.startLocation.y) }
        )
        .onAppear { position.scrollTo(y: focus.map { $0 * scaled } ?? Self.edge + Self.opening * scaled) }
        .onChange(of: page(containing: selected, step: step), initial: true) { _, page in
            eventStore.look(at: DateInterval(start: start(of: page, step: step), end: start(of: page + 1, step: step)))
        }
    }
}

private struct GridPages: View {
    let pages: ClosedRange<Int>
    let step: Int
    let scaled: CGFloat
    let open: (Date, Double?) -> Void

    var body: some View {
        LazyHStack(spacing: 0) {
            ForEach(pages, id: \.self) { page in
                GridPage(page: page, step: step, scaled: scaled, open: open)
                    .padding(.leading, TimeGrid.overhang)
                    .containerRelativeFrame(.horizontal)
            }
        }
        .scrollTargetLayout()
    }
}

private struct GridPage: View {
    private static let nowDot: CGFloat = 10
    private static let shortest: CGFloat = 15
    private static let gap: CGFloat = 1.5

    let page: Int
    let step: Int
    let scaled: CGFloat
    let open: (Date, Double?) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days(of: page, step: step), id: \.self) { day in
                column(day)
            }
        }
    }

    private func column(_ day: Date) -> some View {
        GeometryReader { proxy in
            let all = slots(on: day, width: proxy.size.width)
            ForEach(all.filter { !$0.folded }, id: \.event) { slot in
                let height = max((slot.bottom - slot.top) * scaled - 2 * Self.gap, Self.shortest)
                EventPill(title: slot.event.label, tone: slot.event.tone, detail: slot.event.duration, declined: slot.event.declined,
                          size: CGSize(width: max(0, proxy.size.width * slot.width - 2), height: height))
                    .opacity(slot.event.end < .now ? 0.7 : 1)
                    .background {
                        let ring: CGFloat = slot.stacked ? 1 : 0
                        RoundedRectangle(cornerRadius: EventPill.radius(height) + ring, style: .continuous).fill(Color.canvas).padding(-ring)
                    }
                    .offset(x: proxy.size.width * slot.left, y: slot.top * scaled + Self.gap)
                    .onTapGesture { eventStore.open(slot.event) }
            }
            ForEach(folds(all), id: \.row) { fold in
                let height = max((fold.bottom - fold.top) * scaled - 2 * Self.gap, Self.shortest)
                Text("+\(fold.count)")
                    .font(.allo(EventPill.narrowPoints, weight: 700))
                    .monospacedDigit()
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.top, EventPill.narrowTop(height))
                    .frame(width: max(0, proxy.size.width * fold.width - 2), height: height, alignment: .top)
                    .background(Color.cardInk.opacity(0.06), in: .rect(cornerRadius: EventPill.radius(height), style: .continuous))
                    .background(Color.canvas, in: .rect(cornerRadius: EventPill.radius(height), style: .continuous))
                    .contentShape(.rect)
                    .offset(x: proxy.size.width * fold.left, y: fold.top * scaled + Self.gap)
                    .onTapGesture { open(day, fold.top) }
                    .accessibilityElement()
                    .accessibilityLabel("\(fold.count) more events")
                    .accessibilityAddTraits(.isButton)
            }
        }
        .padding(.leading, TimeGrid.inset(step))
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .leading) {
            if step > 1 { Rectangle().fill(Color.gridLine).frame(width: TimeGrid.line) }
        }
        .overlay(alignment: .topLeading) { nowLine(day) }
    }

    private func nowLine(_ day: Date) -> some View {
        TimelineView(.everyMinute) { context in
            let y = hours(context.date, in: day) * scaled
            if Calendar.current.isDate(day, inSameDayAs: context.date) {
                Rectangle()
                    .fill(Color.nowLine)
                    .frame(height: 2)
                    .overlay(alignment: .leading) {
                        Circle()
                            .fill(Color.nowLine)
                            .frame(width: Self.nowDot, height: Self.nowDot)
                            .offset(x: -TimeGrid.overhang)
                    }
                    .offset(y: y - 1)
            }
        }
        .allowsHitTesting(false)
    }

    private func folds(_ slots: [Slot]) -> [Fold] {
        Dictionary(grouping: slots.filter(\.folded), by: \.row).values.map { group in
            Fold(row: group[0].row, count: group.count, top: group.map(\.top).min()!, bottom: group.map(\.bottom).max()!,
                 left: group[0].left, width: group[0].width)
        }
    }

    private func slots(on day: Date, width: CGFloat) -> [Slot] {
        guard width > 0 else { return [] }
        let shortest = Double(Self.shortest / scaled)
        let together = Double(EventPill.titleHeight(CGSize(width: width, height: scaled)) / scaled)
        let cascade = Double(EventPill.lead(width) / width)
        let deepest = max(0, 1 - Double(EventPill.narrowest / width))
        let readable = Double(EventPill.readable / width)
        let fold = Double(EventPill.foldWidth / width)
        let sorted = eventStore.events(on: day)
            .filter { !$0.inAllDayRow }
            .map { Slot(event: $0, top: hours($0.start, in: day), bottom: hours($0.end, in: day)) }
            .sorted { ($0.top, $1.bottom) < ($1.top, $0.bottom) }
        var placed: [Slot] = []
        var row: Range<Int> = 0..<0
        var columns: [Double] = []
        for var slot in sorted {
            let end = max(slot.bottom, slot.top + shortest)
            let under = placed.indices.filter { placed[$0].top < end && slot.top < max(placed[$0].bottom, placed[$0].top + shortest) }
            let inset = under.map { placed[$0].left + cascade }.max() ?? 0
            if inset > deepest, let fold = under.last(where: { placed[$0].folded }) {
                slot.folded = true
                slot.joined = true
                slot.row = placed[fold].row
                slot.left = placed[fold].left
                slot.width = placed[fold].width
                placed.append(slot)
                continue
            }
            if under.contains(where: { row.contains($0) && slot.top - placed[$0].top < together }) {
                slot.column = AllDayRow.pack(slot.top, end, into: &columns)
                slot.left = placed[row.lowerBound].left
                slot.stacked = placed[row.lowerBound].stacked
                placed.append(slot)
                row = row.lowerBound..<placed.count
            } else {
                columns = [end]
                slot.left = min(inset, deepest)
                slot.stacked = !under.isEmpty
                placed.append(slot)
                row = placed.count - 1..<placed.count
            }
            let left = placed[row.lowerBound].left
            let room = 1 - left
            let crowded = Double(columns.count) * readable > room
            let shown = crowded ? max(1, Int((room - fold) / readable)) : columns.count
            let share = crowded ? (room - fold) / Double(shown) : room / Double(shown)
            for index in row where !placed[index].joined {
                let column = placed[index].column
                placed[index].folded = crowded && column >= shown
                placed[index].row = row.lowerBound
                placed[index].width = placed[index].folded ? fold : share
                placed[index].left = left + share * Double(min(column, shown))
            }
        }
        return placed
    }
}

private struct Slot {
    let event: CalendarEvent
    let top: Double
    let bottom: Double
    var column = 0
    var left = 0.0
    var width = 1.0
    var stacked = false
    var folded = false
    var joined = false
    var row = 0
}

private struct Fold {
    let row: Int
    let count: Int
    let top: Double
    let bottom: Double
    let left: Double
    let width: Double
}

private func hours(_ date: Date, in day: Date) -> Double {
    guard date > day else { return 0 }
    guard Calendar.current.isDate(date, inSameDayAs: day) else { return 24 }
    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
    return Double(parts.hour!) + Double(parts.minute!) / 60
}
