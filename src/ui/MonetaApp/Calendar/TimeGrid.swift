import Moneta
import SwiftUI

@MainActor func week(of day: Date) -> [Date] {
    days(of: page(containing: day, step: 7), step: 7)
}

func isFirstOfMonth(_ day: Date) -> Bool {
    Calendar.current.component(.day, from: day) == 1
}

func window(around page: Int) -> ClosedRange<Int> {
    let block = Int((Double(page) / 100).rounded(.down)) * 100
    return block - 100...block + 200
}

@MainActor private var anchor: Date {
    Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1 + (eventStore.weekStart.rawValue + 5) % 7))!
}

@MainActor private func daysSinceAnchor(_ day: Date) -> Int {
    Calendar.current.dateComponents([.day], from: anchor, to: Calendar.current.startOfDay(for: day)).day!
}

@MainActor private func lead(_ step: Int) -> Int {
    step == 7 || step == 1 ? 0 : daysSinceAnchor(.now) % step
}

@MainActor func start(of page: Int, step: Int) -> Date {
    Calendar.current.date(byAdding: .day, value: page * step + lead(step), to: anchor)!
}

@MainActor func page(containing day: Date, step: Int) -> Int {
    Int((Double(daysSinceAnchor(day) - lead(step)) / Double(step)).rounded(.down))
}

@MainActor func days(of page: Int, step: Int) -> [Date] {
    let first = start(of: page, step: step)
    return (0..<step).map { Calendar.current.date(byAdding: .day, value: $0, to: first)! }
}

@MainActor func columns(of page: Int, step: Int) -> [Date] {
    let days = days(of: page, step: step)
    return step == 7 && !preferences.saved.weekends ? days.filter { !Calendar.current.isDateInWeekend($0) } : days
}

struct TimeGrid: View {
    enum Hold: Int { case creates, moves }

    static let design = Design("Hold", count: 2)
    private static var hold: Hold { Hold(rawValue: design.pick)! }

    static let edge: CGFloat = 16
    static let overhang: CGFloat = 4
    static let line: CGFloat = 1
    private static let hour: CGFloat = 64
    private static let zooms: ClosedRange<CGFloat> = 0.5...1
    private static let opening = 7.5
    private static let label: CGFloat = 14
    private static let space = "grid"
    fileprivate static let sweepSlop: CGFloat = 4
    private static let grip: CGFloat = 22
    private static let edgeZone: CGFloat = 28
    private static let edgeDwell = Duration.milliseconds(600)
    private static let createDwell = Duration.milliseconds(600)
    private static let tapDelay = 0.3
    private static let edgeRepeat = Duration.milliseconds(900)
    private static let climbZone: CGFloat = 64
    private static let climbFastest: CGFloat = 10
    private static let handle: CGFloat = 10
    private static let handleTouch: CGFloat = 44
    static let lift: CGFloat = 1.04
    private static let frame = Duration.milliseconds(16)
    private static let liftedShadow = (opacity: 0.18, radius: 12.0, y: 6.0)
    private static let restingShadow = (opacity: 0.08, radius: 4.0, y: 2.0)

    static let rail: CGFloat = 67

    static func gutter(_ step: Int) -> CGFloat { step == 1 ? rail - inset(step) : rail }
    static func inset(_ step: Int) -> CGFloat { step == 1 ? 6 : 2 }
    static func trail(_ step: Int) -> CGFloat { step == 1 ? 14 : 0 }

    @Binding var selected: Date
    let step: Int
    var scrolled: (CGFloat) -> Void = { _ in }
    @State private var position = ScrollPosition(edge: .top)
    @State private var zoom: CGFloat = 1
    @State private var pinch: (zoom: CGFloat, time: CGFloat)?
    @State private var offset: CGFloat = 0
    @State private var viewport = CGSize.zero
    @State private var onScreen = CGRect.zero
    @State private var barFrame = CGRect.zero
    @State private var allDayOpen = false
    @State private var drag: GridDrag?
    @State private var paging: (direction: Int, task: Task<Void, Never>)?
    @State private var climbing: Task<Void, Never>?
    @State private var dwelling: Task<Void, Never>?
    @State private var turns = 0
    @State private var settles = 0
    @State private var pops = 0
    @State private var resizing: EventDrag?

    private var scaled: CGFloat { Self.hour * zoom }
    private var furthest: CGFloat { max(24 * scaled + TabBar.clearance - viewport.height, 0) }
    private var single: Bool { step == 1 }
    private var gutter: CGFloat { Self.gutter(step) }
    private var column: CGFloat { (viewport.width - gutter - Self.trail(step)) / CGFloat(shown.count) }
    private var inner: CGFloat { column - Self.inset(step) }
    private var shown: [Date] { columns(of: page(containing: selected, step: step), step: step) }

    private func settle(finger: CGFloat) {
        guard let start = pinch else { return }
        pinch = nil
        let target = min(max(zoom, Self.zooms.lowerBound), Self.zooms.upperBound)
        guard target != zoom else { return }
        Spring(from: zoom, velocity: 0, to: target, start: .now, response: 0.35, damping: 1).run { value in
            guard pinch == nil else { return false }
            zoom = value
            position.scrollTo(y: start.time * scaled - finger)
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
        let dates = shown
        let allDay = AllDayRow.bars(dates.flatMap(eventStore.events), across: dates)
        VStack(spacing: 0) {
            allDayRow(allDay, dates: dates)
            grid
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: drag?.lifted == true && drag?.row != nil) { _, lifted in lifted }
        .sensoryFeedback(.impact(flexibility: .soft), trigger: pops)
        .sensoryFeedback(.selection, trigger: eventStore.sketch.map { [$0.start, $0.end] }) { old, new in
            old != nil && new != nil && (resizing != nil || drag?.row == nil && drag != nil)
        }
        .sensoryFeedback(.selection, trigger: drag.map { [$0.start, $0.end] }) { old, new in old != nil && new != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: turns)
        .onChange(of: eventStore.drawn.version) { _, version in
            landed(version)
            receive(version)
        }
        .onDisappear { clear() }
        .hotReload()
    }

    private func allDayRow(_ bars: [AllDayRow.Bar], dates: [Date]) -> some View {
        let folds = AllDayRow.laneCount(bars) > AllDayRow.collapsedLanes
        let toggle = { withAnimation(.change) { allDayOpen.toggle() } }
        let lane: CGFloat = single ? 28 : 26
        let start = gutter + Self.inset(step) - 2
        let width = (viewport.width - start - Self.trail(step)) / CGFloat(dates.count)
        let collapsed = folds && !allDayOpen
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
            AllDayRow(bars: bars, width: width, height: lane,
                      collapsed: collapsed, less: folds && allDayOpen && single, toggle: toggle, narrow: !single)
                .frame(minHeight: lane, alignment: .top)
                .overlay(alignment: .topLeading) {
                    liftedBar(width: width, height: lane, dates: dates)
                    sketchBar(width: width, height: lane, dates: dates)
                }
                .contentShape(.rect)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { barFrame = $0 }
                .gesture(LongPress(enabled: eventStore.opened == nil) { state, point in
                    held(state) { allDayHold(at: point, bars: bars, width: width, lane: lane, collapsed: collapsed, dates: dates) }
                        moved: { trackBar(point, width: width, start: start) }
                })
        }
        .padding(.top, 2)
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) { Hairline(color: .gridLine) }
        .background {
            if !single {
                HStack(spacing: 0) {
                    ForEach(dates, id: \.self) { _ in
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
                ForEach(1...24, id: \.self) { index in
                    Hairline(inset: gutter, color: .gridLine)
                        .offset(y: CGFloat(index) * scaled - Self.line / 2)
                }
                ForEach(1..<24, id: \.self) { index in
                    Text(Locale.autoupdatingCurrent.clock(index, short: true))
                        .font(.allo(12, weight: 600))
                        .foregroundStyle(Color.muted)
                        .frame(height: Self.label)
                        .overlay(alignment: .topLeading) {
                            if let second = secondHour(index) {
                                Text(second).font(.allo(10, weight: 600)).foregroundStyle(Color.muted).fixedSize().offset(y: Self.label)
                            }
                        }
                        .offset(x: Self.edge, y: CGFloat(index) * scaled - Self.label / 2)
                }
                ScrollView(.horizontal) {
                    GridPages(pages: window(around: page(containing: selected, step: step)), step: step, scaled: scaled)
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: current)
                .scrollIndicators(.hidden)
                .scrollDisabled(drag != nil && drag?.selected == false)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { scrolled($1) }
                .padding(.leading, gutter - Self.overhang)
                .padding(.trailing, Self.trail(step))
                liftedBlock
                sketchLayer
            }
            .frame(height: 24 * scaled, alignment: .top)
            .coordinateSpace(.named(Self.space))
            .gesture(LongPress(enabled: eventStore.opened == nil) { state, point in held(state) { gridHold(at: point) } moved: { trackGrid(point) } })
            .padding(.bottom, TabBar.clearance)
        }
        .scrollPosition($position)
        .scrollDisabled(drag != nil && drag?.selected == false || eventStore.opened?.new == true)
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { offset = $1 }
        .onGeometryChange(for: CGSize.self, of: \.size) { viewport = $0 }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { onScreen = $0 }
        .onChange(of: todoStore.finger) { carry() }
        .simultaneousGesture(TapGesture().onEnded { Task { if let drag, drag.selected, drag.letGo.timeIntervalSinceNow < -Self.tapDelay { clear() } } })
        .highPriorityGesture(
            MagnifyGesture()
                .onChanged { value in
                    let finger = value.startLocation.y
                    let start = pinch ?? (zoom, (offset + finger) / scaled)
                    pinch = start
                    zoom = Spring.rubberBand(start.zoom * value.magnification, in: Self.zooms)
                    position.scrollTo(y: start.time * scaled - finger)
                }
                .onEnded { value in settle(finger: value.startLocation.y) }
        )
        .onAppear { position.scrollTo(y: Self.opening * scaled) }
        .onChange(of: eventStore.opened?.id) {
            guard let opened = eventStore.opened, opened.reveals else { return }
            reveal(opened.times.start)
        }
        .onChange(of: eventStore.sketch?.start) { old, start in
            guard old != nil, let start, eventStore.opened?.new == true, resizing == nil, eventStore.sketch?.allDay == false else { return }
            let top = self.top(of: start)
            if top < offset || top > offset + viewport.height / 3 { reveal(start) }
        }
        .onChange(of: page(containing: selected, step: step), initial: true) { _, page in
            eventStore.look(at: DateInterval(start: start(of: page, step: step), end: start(of: page + 1, step: step)))
        }
    }

    private func secondHour(_ hour: Int) -> String? {
        guard let zone = preferences.secondZone,
              let moment = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: selected) else { return nil }
        return moment.clock(in: zone, short: true)
    }

    private func top(of start: Date) -> CGFloat {
        GridPage.hours(start, in: Calendar.current.startOfDay(for: start)) * scaled
    }

    private func reveal(_ start: Date) {
        withAnimation(.settle) { position.scrollTo(y: min(top(of: start), furthest)) }
    }

    @ViewBuilder private var liftedBlock: some View {
        if let drag, !drag.bar, let row = drag.row {
            let days = shown.indices.filter { day in
                let next = Calendar.current.date(byAdding: .day, value: 1, to: shown[day])!
                return drag.start < next && (drag.end > shown[day] || drag.start >= shown[day])
            }
            ForEach(days, id: \.self) { day in liftedPiece(drag, of: row, day: day, first: day == days.first, last: day == days.last) }
        }
    }

    private func liftedPiece(_ drag: GridDrag, of row: CalendarEvent, day: Int, first: Bool, last: Bool) -> some View {
        let top = GridPage.hours(drag.start, in: shown[day])
        let height = max((max(GridPage.hours(drag.end, in: shown[day]), top) - top) * scaled - 2 * GridPage.gap, GridPage.shortest)
        let width = max(0, inner * drag.width - 2)
        let event = CalendarEvent(id: row.id, title: row.title, start: drag.start, end: drag.end, tone: row.tone)
        let shadow = drag.lifted ? Self.liftedShadow : Self.restingShadow
        return EventPill(title: event.label, tone: event.tone, detail: event.duration, answer: row.answer, size: CGSize(width: width, height: height))
            .scaleEffect(drag.lifted ? Self.lift : 1)
            .shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, y: shadow.y)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
                .onChanged { value in pick(.move, from: value.startLocation, to: value.location) }
                .onEnded { _ in release() })
            .onTapGesture { reopen() }
            .speaks(event)
            .overlay(alignment: .topTrailing) { if drag.grabbable && first { handle(.start) } }
            .overlay(alignment: .bottomLeading) { if drag.grabbable && last { handle(.end) } }
            .offset(x: gutter + CGFloat(day) * column + Self.inset(step) + inner * drag.left,
                    y: top * scaled + GridPage.gap)
            .animation(.pop, value: drag.start)
            .animation(.pop, value: drag.end)
            .animation(.pop, value: drag.lifted)
            .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: .identity))
    }

    @ViewBuilder private var sketchLayer: some View {
        if let sketch = eventStore.sketch, !sketch.allDay, eventStore.opened?.new != false, todoStore.carried == nil, todoStore.dropped == nil,
           let day = shown.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: sketch.start) }) {
            let top = GridPage.hours(sketch.start, in: shown[day])
            let bottom = max(GridPage.hours(sketch.end, in: shown[day]), top)
            let left = gutter + CGFloat(day) * column
            let lifted = resizing != nil || drag != nil && drag?.row == nil
            NewEventBlock(title: sketch.title, tone: sketch.tone,
                          size: CGSize(width: max(0, inner - 2), height: max((bottom - top) * scaled - 2 * GridPage.gap, GridPage.shortest)),
                          lifted: lifted, saved: sketch.landing != nil, settles: settles)
                .contentShape(.rect)
                .gesture(eventStore.opened?.new == true ? resize(on: shown[day]) : nil)
                .offset(x: left + Self.inset(step), y: top * scaled + GridPage.gap)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { eventStore.sketchFrame = $0 }
                .animation(.follow, value: sketch.start)
                .animation(.follow, value: sketch.end)
                .transition(.identity)
                .accessibilityHint(eventStore.opened == nil ? "" : "Drag its top or bottom edge to change the time")
        }
    }

    @ViewBuilder private func sketchBar(width: CGFloat, height: CGFloat, dates: [Date]) -> some View {
        if let sketch = eventStore.sketch, sketch.allDay, eventStore.opened?.new != false,
           let first = dates.firstIndex(where: { $0 >= Calendar.current.startOfDay(for: sketch.start) && $0 < sketch.end }),
           let last = dates.lastIndex(where: { $0 >= Calendar.current.startOfDay(for: sketch.start) && $0 < sketch.end }) {
            NewEventBlock(title: sketch.title, tone: sketch.tone, size: CGSize(width: width * CGFloat(last - first + 1) - 4, height: height),
                          lifted: drag?.bar == true && drag?.row == nil, saved: sketch.landing != nil, settles: settles, chip: true)
                .offset(x: width * CGFloat(first) + 2)
                .allowsHitTesting(false)
                .transition(.identity)
        }
    }

    private func resize(on day: Date) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard let sketch = eventStore.sketch else { return }
                if resizing == nil {
                    let top = GridPage.hours(sketch.start, in: day) * scaled, bottom = GridPage.hours(sketch.end, in: day) * scaled
                    let y = value.startLocation.y
                    let toEnd = abs(y - bottom), toStart = abs(y - top)
                    guard min(toEnd, toStart) <= Self.grip else { return }
                    let handle: EventDrag.Handle = toEnd <= toStart ? .end : .start
                    resizing = EventDrag(start: sketch.start, end: sketch.end, handle: handle,
                                         at: EventDrag.time(on: day, hour: y / scaled, calendar: .current))
                }
                guard let resizing else { return }
                let (start, end) = resizing.times(at: EventDrag.time(on: day, hour: value.location.y / scaled, calendar: .current), on: day, calendar: .current)
                eventStore.sketch?.start = start
                eventStore.sketch?.end = end
            }
            .onEnded { _ in
                guard resizing != nil else { return }
                resizing = nil
                settles += 1
            }
    }

    private func handle(_ edge: EventDrag.Handle) -> some View {
        let above = edge == .start
        return Circle()
            .fill(Color.card)
            .stroke(drag?.tone.faint ?? .violet, lineWidth: 2)
            .frame(width: Self.handle, height: Self.handle)
            .frame(width: Self.handleTouch, height: Self.handleTouch, alignment: above ? .bottom : .top)
            .contentShape(.rect)
            .offset(y: (Self.handleTouch - Self.handle / 2) * (above ? -1 : 1))
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { value in pick(edge, from: value.startLocation, to: value.location) }
                .onEnded { _ in release() })
            .accessibilityElement()
            .accessibilityLabel(edge == .start ? "Change start time" : "Change end time")
    }

    @ViewBuilder private func liftedBar(width: CGFloat, height: CGFloat, dates: [Date]) -> some View {
        let moved = drag.map { CalendarEvent(id: "", title: "", start: $0.start, end: $0.end, tone: $0.tone) }
        if let drag, drag.bar, let row = drag.row, let moved, let first = dates.firstIndex(where: moved.overlaps), let last = dates.lastIndex(where: moved.overlaps) {
            EventPill(title: row.label, tone: row.tone, answer: row.answer, chip: true, size: CGSize(width: width * CGFloat(last - first + 1) - 4, height: height))
                .scaleEffect(drag.lifted ? Self.lift : 1)
                .shadow(color: .black.opacity(Self.liftedShadow.opacity), radius: Self.liftedShadow.radius, y: Self.liftedShadow.y)
                .offset(x: width * CGFloat(first) + 2, y: CGFloat(drag.lane) * (height + 2))
                .animation(.pop, value: drag.days)
                .animation(.pop, value: drag.start)
                .allowsHitTesting(false)
        }
    }

    private func held(_ state: UIGestureRecognizer.State, began: () -> Void, moved: () -> Void) {
        switch state {
        case .began:
            withAnimation(.pop) { began() }
        case .changed:
            moved()
        case .ended:
            release()
        default:
            clear()
        }
    }

    private func spot(_ point: CGPoint) -> (day: Date, hour: Double, fraction: Double) {
        let x = point.x - gutter
        let index = min(max(Int((x / column).rounded(.down)), 0), shown.count - 1)
        return (shown[index], point.y / scaled, (x - CGFloat(index) * column - Self.inset(step)) / inner)
    }

    private var carriedPoint: CGPoint? {
        guard let finger = todoStore.finger, onScreen.contains(finger) else { return nil }
        return CGPoint(x: finger.x - onScreen.minX, y: finger.y - onScreen.minY + offset)
    }

    private func carry() {
        if todoStore.carried != nil, drag?.selected == true { clear() }
        guard drag == nil else { return }
        let point = carriedPoint
        climb(point)
        guard let todo = todoStore.carried?.todo else { return }
        guard eventStore.opened == nil else {
            if todoStore.carried?.start != nil { todoStore.carried?.start = nil }
            return
        }
        guard let point else { return todoStore.unhover() }
        let (day, hour, _) = spot(point)
        let length = eventStore.length(of: todo)
        let finger = EventDrag.time(on: day, hour: min(hour, 23.99), calendar: .current)
        let (start, end) = EventDrag.held(at: finger, calendar: .current, length: length)
        let top = GridPage.hours(start, in: day), bottom = max(GridPage.hours(end, in: day), top)
        todoStore.carried?.slot = slotFrame(day: shown.firstIndex(of: day)!, top: top, bottom: bottom)
        todoStore.carried?.clip = onScreen
        guard start != todoStore.carried?.start else { return }
        todoStore.hover(from: start, to: end)
    }

    private func slotFrame(day: Int, top: Double, bottom: Double, left: Double = 0, width: Double = 1) -> CGRect {
        let x: CGFloat = gutter + CGFloat(day) * column + Self.inset(step) + inner * CGFloat(left)
        let y: CGFloat = CGFloat(top) * scaled + GridPage.gap - offset
        let height: CGFloat = CGFloat(bottom - top) * scaled - 2 * GridPage.gap
        return CGRect(x: onScreen.minX + x, y: onScreen.minY + y, width: max(0, inner * CGFloat(width) - 2), height: max(height, GridPage.shortest))
    }

    private func receive(_ version: Int) {
        guard var dropped = todoStore.dropped, !dropped.monthly, dropped.ready(at: version) else { return }
        dropped.landed = true
        if let event = dropped.drawn, let day = shown.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: event.start) }),
           let slot = GridPage.slots(on: shown[day], width: inner, scaled: scaled).first(where: { $0.event == event }), !slot.folded {
            dropped.place = .slot(event)
            dropped.frame = slotFrame(day: day, top: slot.top, bottom: slot.bottom, left: slot.left, width: slot.width)
            dropped.covers = true
            eventStore.lifted = event
        }
        todoStore.dropped = dropped
    }

    private func gridHold(at point: CGPoint) {
        let (day, hour, fraction) = spot(point)
        let time = EventDrag.time(on: day, hour: hour, calendar: .current)
        if let drag, drag.selected {
            let end = max(drag.end, drag.start + Double(GridPage.shortest / scaled) * 3600)
            if time < drag.start || time > end || fraction < drag.left || fraction > drag.left + drag.width { clear() }
        }
        guard drag == nil, eventStore.opened == nil else { return }
        let hit = GridPage.slots(on: day, width: inner, scaled: scaled).last { slot in
            !slot.folded && !slot.event.fromHealth && slot.left <= fraction && fraction <= slot.left + slot.width
                && slot.top <= hour && hour <= max(slot.bottom, slot.top + Double(GridPage.shortest / scaled))
        }
        guard let hit, eventStore.editable(hit.event) else { return create(at: point) }
        drag = GridDrag(row: hit.event, rule: EventDrag(start: hit.event.start, end: hit.event.end, handle: .move, at: time),
                        origin: point, left: hit.left, width: hit.width)
        eventStore.lifted = hit.event
        switch Self.hold {
        case .creates:
            drag?.lifted = false
            drag?.creates = true
            pops += 1
        case .moves:
            dwelling = Task {
                do { try await Task.sleep(for: Self.createDwell) } catch { return }
                guard !Task.isCancelled else { return }
                withAnimation(.pop) { create(at: point) }
            }
        }
    }

    private func create(at point: CGPoint) {
        stopMoving()
        let (day, hour, _) = spot(point)
        let time = EventDrag.time(on: day, hour: hour, calendar: .current)
        let held = EventDrag.held(at: time, calendar: .current, length: preferences.eventLength)
        drag = GridDrag(rule: EventDrag(start: held.start, end: held.end, handle: .end, at: time), origin: point)
        eventStore.lifted = nil
        eventStore.sketch = EventStore.Sketch(start: held.start, end: held.end, allDay: false, tone: eventStore.homeTone)
        pops += 1
    }

    private func pick(_ handle: EventDrag.Handle, from start: CGPoint, to point: CGPoint) {
        guard var picked = drag else { return }
        if picked.selected {
            let (day, hour, _) = spot(start)
            picked.rule = EventDrag(start: picked.start, end: picked.end, handle: handle, at: EventDrag.time(on: day, hour: hour, calendar: .current))
            picked.selected = false
            picked.picked = true
            picked.lifted = true
            drag = picked
        }
        trackGrid(point)
    }

    private func trackGrid(_ point: CGPoint) {
        guard var moving = drag, moving.landing == nil, !moving.selected else { return }
        moving.point = point
        if moving.creates {
            guard moving.strayed else { return }
            create(at: moving.origin)
            return trackGrid(point)
        }
        if moving.strayed { dwelling?.cancel() }
        let (day, hour, _) = spot(point)
        if let row = moving.row, moving.rule.handle == .move {
            guard row.allDay || moving.picked || point.y >= offset else { return raise(moving, to: day) }
            if row.allDay {
                (moving.start, moving.end) = EventDrag.held(at: EventDrag.time(on: day, hour: min(hour, 23.99), calendar: .current), calendar: .current)
                edge(point.x < gutter ? -1 : point.x > viewport.width - Self.edgeZone ? 1 : 0, when: true)
                switchRow(&moving, bar: false)
                return climb(point)
            }
            switchRow(&moving, bar: false)
        }
        guard !moving.bar else { return }
        if moving.row == nil {
            let anchor = Calendar.current.startOfDay(for: moving.rule.start)
            let time = EventDrag.time(on: anchor, hour: hour, calendar: .current)
            if moving.swept || abs(point.y - moving.origin.y) > Self.sweepSlop {
                moving.swept = true
                let (start, end) = EventDrag.swept(from: moving.rule.start, to: time + EventDrag.slot / 2, calendar: .current)
                eventStore.sketch?.start = start
                eventStore.sketch?.end = end
            }
        } else {
            (moving.start, moving.end) = moving.rule.times(at: EventDrag.time(on: day, hour: hour, calendar: .current), on: day, calendar: .current)
            edge(point.x < gutter ? -1 : point.x > viewport.width - Self.edgeZone ? 1 : 0, when: moving.rule.handle == .move)
        }
        drag = moving
        climb(point)
    }

    private func raise(_ moving: GridDrag, to day: Date) {
        var moving = moving
        (moving.start, moving.end) = (day, shift(day, 1))
        edge(0, when: true)
        climb(nil)
        switchRow(&moving, bar: true)
    }

    private func switchRow(_ moving: inout GridDrag, bar: Bool) {
        if moving.bar != bar { turns += 1 }
        moving.bar = bar
        drag = moving
    }

    private func pull(_ point: CGPoint) -> CGFloat {
        let seen = point.y - offset
        let up = min(max(1 - seen / Self.climbZone, 0), 1)
        let down = min(max(1 - (viewport.height - seen) / Self.climbZone, 0), 1)
        return down * down - up * up
    }

    private func climb(_ point: CGPoint?) {
        let climbs = point.map(pull) ?? 0 != 0
        guard climbs != (climbing != nil) else { return }
        climbing?.cancel()
        climbing = climbs ? Task {
            while true {
                do { try await Task.sleep(for: Self.frame) } catch { return }
                guard let point = drag?.point ?? carriedPoint else { continue }
                let next = min(max(offset + pull(point) * Self.climbFastest, 0), furthest)
                guard next != offset else { continue }
                let moved = next - offset
                offset = next
                position.scrollTo(y: next)
                if drag == nil { carry() } else { trackGrid(CGPoint(x: point.x, y: point.y + moved)) }
            }
        } : nil
    }

    private func allDayHold(at point: CGPoint, bars: [AllDayRow.Bar], width: CGFloat, lane: CGFloat, collapsed: Bool, dates: [Date]) {
        if drag?.selected == true { clear() }
        guard drag == nil, eventStore.opened == nil else { return }
        let day = min(max(Int((point.x / width).rounded(.down)), 0), dates.count - 1)
        let row = Int((point.y / (lane + 2)).rounded(.down))
        let hit = bars.first { $0.lane == row && $0.first <= day && day <= $0.last && (!collapsed || $0.lane < AllDayRow.collapsedLanes) }
        guard let hit else {
            let start = Calendar.current.startOfDay(for: dates[day])
            eventStore.sketch = EventStore.Sketch(start: start, end: Calendar.current.date(byAdding: .day, value: 1, to: start)!, allDay: true, tone: eventStore.homeTone)
            drag = GridDrag(rule: EventDrag(start: start, end: start, handle: .move, at: start), origin: point, bar: true)
            pops += 1
            return
        }
        guard eventStore.editable(hit.event) else { return }
        drag = GridDrag(row: hit.event, rule: EventDrag(start: hit.event.start, end: hit.event.end, handle: .move, at: hit.event.start),
                        origin: point, bar: true, lane: hit.lane, grab: day)
        eventStore.lifted = hit.event
    }

    private func trackBar(_ point: CGPoint, width: CGFloat, start: CGFloat) {
        guard var moving = drag, let row = moving.row, moving.landing == nil, !moving.selected else { return }
        let below = barFrame.minY + point.y - onScreen.minY
        if row.allDay, below > 0 { return trackGrid(CGPoint(x: barFrame.minX + point.x - onScreen.minX, y: below + offset)) }
        climb(nil)
        moving.point = point
        let calendar = Calendar.current
        let dates = shown
        let day = min(max(Int((point.x / width).rounded(.down)), 0), dates.count - 1)
        let moved = calendar.dateComponents([.day], from: dates[moving.grab], to: dates[day]).day!
        let first = calendar.startOfDay(for: moving.rule.start)
        let lead = calendar.dateComponents([.day], from: shown[0], to: first).day!
        let length = calendar.dateComponents([.day], from: first, to: moving.rule.end.addingTimeInterval(-1)).day! + 1
        moving.days = min(max(moved + moving.turned, min(-lead, moving.turned)), max(step - length - lead, moving.turned))
        edge(point.x < 0 ? -1 : point.x > width * CGFloat(dates.count) - Self.edgeZone ? 1 : 0, when: true)
        (moving.start, moving.end) = (shift(moving.rule.start, moving.days), shift(moving.rule.end, moving.days))
        switchRow(&moving, bar: true)
    }

    private func shift(_ date: Date, _ days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: date)!
    }

    private func edge(_ direction: Int, when allowed: Bool) {
        let direction = allowed ? direction : 0
        guard paging?.direction ?? 0 != direction else { return }
        paging?.task.cancel()
        paging = direction == 0 ? nil : (direction, Task {
            while true {
                do { try await Task.sleep(for: Self.edgeDwell) } catch { return }
                while true {
                    turn(direction)
                    do { try await Task.sleep(for: Self.edgeRepeat) } catch { return }
                }
            }
        })
    }

    private func turn(_ direction: Int) {
        guard let moving = drag else { return }
        let days = direction * step
        withAnimation(.settle) { selected = shift(selected, days) }
        turns += 1
        drag?.turned += days
        guard moving.bar else {
            Task {
                try? await Task.sleep(for: Self.frame)
                trackGrid(moving.point)
            }
            return
        }
        drag?.days += days
        drag?.start = shift(moving.rule.start, moving.days + days)
        drag?.end = shift(moving.rule.end, moving.days + days)
    }

    private func release() {
        stopMoving()
        guard var dropped = drag, dropped.landing == nil else { return }
        guard let row = dropped.row else {
            drag = nil
            settles += 1
            if eventStore.opened == nil, !eventStore.draft() { eventStore.sketch = nil }
            return
        }
        guard dropped.start != dropped.rule.start || dropped.end != dropped.rule.end else {
            if dropped.bar { return clear() }
            dropped.lifted = false
            dropped.creates = false
            dropped.selected = true
            dropped.letGo = .now
            drag = dropped
            return
        }
        dropped.lifted = false
        dropped.landing = .max
        drag = dropped
        eventStore.move(row, to: dropped.start, dropped.end, allDay: dropped.bar == row.inAllDayRow ? nil : dropped.bar) { stamp in
            guard let stamp else { return springBack() }
            drag?.landing = stamp
            landed(eventStore.drawn.version)
        }
    }

    private func landed(_ version: Int) {
        guard let dropped = drag, dropped.selected || dropped.landing.map({ version >= $0 }) == true else { return }
        let day = Calendar.current.startOfDay(for: dropped.start)
        guard let row = dropped.row, !dropped.bar,
              let slot = GridPage.slots(on: day, width: inner, scaled: scaled).first(where: { $0.event.id == row.id && $0.event.start == dropped.start })
        else { return clear() }
        drag = GridDrag(row: slot.event, rule: EventDrag(start: slot.event.start, end: slot.event.end, handle: .move, at: slot.event.start),
                        origin: dropped.point, left: slot.left, width: slot.width)
        drag?.lifted = false
        drag?.selected = true
        eventStore.lifted = slot.event
    }

    private func springBack() {
        guard let rule = drag?.rule, let row = drag?.row else { return }
        withAnimation(.pop) {
            drag?.bar = row.inAllDayRow
            drag?.start = rule.start
            drag?.end = rule.end
            drag?.days = 0
        } completion: {
            clear()
        }
    }

    private func reopen() {
        guard let row = drag?.row, drag?.landing == nil else { return }
        clear()
        eventStore.open(row)
    }

    private func stopMoving() {
        paging?.task.cancel()
        paging = nil
        climbing?.cancel()
        climbing = nil
        dwelling?.cancel()
        dwelling = nil
    }

    private func clear() {
        if let drag, drag.row == nil, eventStore.opened == nil {
            eventStore.sketch = nil
        }
        stopMoving()
        drag = nil
        eventStore.lifted = nil
    }
}

private struct GridDrag {
    var row: CalendarEvent?
    var rule: EventDrag
    var origin: CGPoint
    var point: CGPoint
    var start: Date
    var end: Date
    var left = 0.0
    var width = 1.0
    var bar = false
    var lane = 0
    var grab = 0
    var days = 0
    var turned = 0
    var swept = false
    var lifted = true
    var selected = false
    var picked = false
    var creates = false
    var letGo = Date.distantPast
    var landing: Int?

    var grabbable: Bool { selected || creates }
    @MainActor var strayed: Bool { hypot(point.x - origin.x, point.y - origin.y) > TimeGrid.sweepSlop }

    @MainActor var tone: Tone { row?.tone ?? eventStore.homeTone }

    init(row: CalendarEvent? = nil, rule: EventDrag, origin: CGPoint, left: Double = 0, width: Double = 1,
         bar: Bool = false, lane: Int = 0, grab: Int = 0) {
        self.row = row
        self.rule = rule
        self.origin = origin
        point = origin
        start = rule.start
        end = rule.end
        self.left = left
        self.width = width
        self.bar = bar
        self.lane = lane
        self.grab = grab
    }
}
