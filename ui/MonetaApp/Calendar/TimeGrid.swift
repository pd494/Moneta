import Moneta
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
    private static let space = "grid"
    private static let sweepSlop: CGFloat = 4
    private static let grip: CGFloat = 22
    private static let reveal: CGFloat = 14
    private static let edgeZone: CGFloat = 28
    private static let edgeDwell = Duration.milliseconds(600)
    private static let edgeRepeat = Duration.milliseconds(900)
    private static let climbZone: CGFloat = 64
    private static let climbFastest: CGFloat = 10
    private static let handle: CGFloat = 10
    private static let handleTouch: CGFloat = 44
    static let lift: CGFloat = 1.04
    private static let frame = Duration.milliseconds(16)
    private static let liftedShadow = (opacity: 0.18, radius: 12.0, y: 6.0)
    private static let restingShadow = (opacity: 0.08, radius: 4.0, y: 2.0)
    private static let opensAfter = Duration.milliseconds(140)
    private static let guidesLinger = Duration.milliseconds(250)
    private static let snap = Animation.spring(duration: 0.25, bounce: 0.3)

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
    @State private var drag: GridDrag?
    @State private var paging: (direction: Int, task: Task<Void, Never>)?
    @State private var climbing: Task<Void, Never>?
    @State private var turns = 0
    @State private var guides = false
    @State private var settles = 0
    @State private var pops = 0
    @State private var flipped = false
    @State private var resizing: EventDrag?
    @State private var gridTop: CGFloat = 0

    private var scaled: CGFloat { Self.hour * zoom }
    private var single: Bool { step == 1 }
    private var gutter: CGFloat { Self.gutter(step) }
    private var column: CGFloat { (viewport.width - gutter - Self.trail(step)) / CGFloat(step) }
    private var inner: CGFloat { column - Self.inset(step) }
    private var shown: [Date] { days(of: page(containing: selected, step: step), step: step) }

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
        .onChange(of: eventStore.cardTop) { reveal() }
        .sensoryFeedback(.selection, trigger: drag.map { [$0.start, $0.end] }) { old, new in old != nil && new != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: turns)
        .onChange(of: eventStore.drawn.version) { _, version in landed(version) }
        .onDisappear { clear() }
        .hotReload()
    }

    private func allDayRow(_ bars: [AllDayRow.Bar], dates: [Date]) -> some View {
        let folds = AllDayRow.laneCount(bars) > AllDayRow.collapsedLanes
        let toggle = { withAnimation(.spring(duration: 0.3, bounce: 0.15)) { allDayOpen.toggle() } }
        let lane: CGFloat = single ? 28 : 26
        let start: CGFloat = single ? 14 : gutter
        let end: CGFloat = single ? 14 : Self.trail(step)
        let width = (viewport.width - start - end) / CGFloat(step)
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
                      collapsed: collapsed, less: folds && allDayOpen && single, toggle: toggle,
                      more: { day in if single { toggle() } else { open(dates[day], nil) } }, centered: !single)
                .frame(minHeight: lane, alignment: .top)
                .overlay(alignment: .topLeading) {
                    liftedBar(width: width, height: lane, dates: dates)
                    sketchBar(width: width, height: lane, dates: dates)
                }
                .contentShape(.rect)
                .gesture(LongPress(enabled: eventStore.opened == nil) { state, point in
                    held(state) { allDayHold(at: point, bars: bars, width: width, lane: lane, collapsed: collapsed, dates: dates) }
                        moved: { trackBar(point, width: width, start: start) }
                })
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
            .padding(.vertical, Self.edge)
        }
        .scrollPosition($position)
        .scrollDisabled(drag != nil && drag?.selected == false || eventStore.opened?.new == true)
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minY }) { gridTop = $0 }
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { offset = $1 }
        .onGeometryChange(for: CGSize.self, of: \.size) { viewport = $0 }
        .simultaneousGesture(TapGesture().onEnded { Task { if drag?.selected == true { clear() } } })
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

    @ViewBuilder private var liftedBlock: some View {
        if let drag, !drag.bar, drag.row != nil {
            let days = shown.indices.filter { day in
                let next = Calendar.current.date(byAdding: .day, value: 1, to: shown[day])!
                return drag.start < next && (drag.end > shown[day] || drag.start >= shown[day])
            }
            ForEach(days, id: \.self) { day in liftedPiece(drag, day: day, first: day == days.first, last: day == days.last) }
        }
    }

    private func liftedPiece(_ drag: GridDrag, day: Int, first: Bool, last: Bool) -> some View {
        let top = hours(drag.start, in: shown[day])
        let height = max((max(hours(drag.end, in: shown[day]), top) - top) * scaled - 2 * GridPage.gap, GridPage.shortest)
        let width = max(0, inner * drag.width - 2)
        let event = CalendarEvent(id: drag.row?.id ?? "", title: drag.row?.title ?? "", start: drag.start, end: drag.end, tone: drag.tone)
        let shadow = drag.lifted ? Self.liftedShadow : Self.restingShadow
        return EventPill(title: event.label, tone: event.tone, detail: event.duration, size: CGSize(width: width, height: height))
            .scaleEffect(drag.lifted ? Self.lift : 1)
            .shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, y: shadow.y)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
                .onChanged { value in pick(.move, from: value.startLocation, to: value.location) }
                .onEnded { _ in release() })
            .onTapGesture { reopen() }
            .overlay(alignment: .topTrailing) { if drag.selected && first { handle(.start) } }
            .overlay(alignment: .bottomLeading) { if drag.selected && last { handle(.end) } }
            .offset(x: gutter + CGFloat(day) * column + Self.inset(step) + inner * drag.left,
                    y: top * scaled + GridPage.gap)
            .animation(Self.snap, value: drag.start)
            .animation(Self.snap, value: drag.end)
            .animation(Self.snap, value: drag.lifted)
            .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: drag.row == nil ? .scale(scale: 0.9).combined(with: .opacity) : .identity))
            .accessibilityLabel(drag.row == nil ? "New event" : event.label)
    }

    @ViewBuilder private var sketchLayer: some View {
        if let sketch = eventStore.sketch, !sketch.allDay, eventStore.opened?.new != false,
           let day = shown.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: sketch.start) }) {
            let top = hours(sketch.start, in: shown[day])
            let bottom = max(hours(sketch.end, in: shown[day]), top)
            let left = gutter + CGFloat(day) * column
            let lifted = resizing != nil || drag != nil && drag?.row == nil
            DragGuides(tone: sketch.tone, start: sketch.start, end: sketch.end, top: top * scaled, bottom: bottom * scaled,
                       column: left...left + column, guideStart: gutter - 5, width: viewport.width, height: 24 * scaled,
                       flipped: flipped, side: single ? .inside : day >= step - 2 ? .left : .right, shown: guides)
            NewEventBlock(title: sketch.title, tone: sketch.tone,
                          size: CGSize(width: max(0, inner - 2), height: max((bottom - top) * scaled - 2 * GridPage.gap, GridPage.shortest)),
                          lifted: lifted, saved: sketch.landing != nil, settles: settles)
                .contentShape(.rect)
                .gesture(eventStore.opened?.new == true ? resize(on: shown[day]) : nil)
                .offset(x: left + Self.inset(step), y: top * scaled + GridPage.gap)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { eventStore.sketchFrame = $0 }
                .animation(DragGuides.follow, value: sketch.start)
                .animation(DragGuides.follow, value: sketch.end)
                .transition(.asymmetric(insertion: .identity, removal: .scale(scale: 0.9).combined(with: .opacity)))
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
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
        }
    }

    private func resize(on day: Date) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard let sketch = eventStore.sketch else { return }
                if resizing == nil {
                    let top = hours(sketch.start, in: day) * scaled, bottom = hours(sketch.end, in: day) * scaled
                    let y = value.startLocation.y
                    let toEnd = abs(y - bottom), toStart = abs(y - top)
                    guard min(toEnd, toStart) <= Self.grip else { return }
                    let handle: EventDrag.Handle = toEnd <= toStart ? .end : .start
                    resizing = EventDrag(start: sketch.start, end: sketch.end, handle: handle,
                                         at: EventDrag.time(on: day, hour: y / scaled, calendar: .current))
                    flipped = handle == .start
                    guides = true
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
                fadeGuides()
                reveal()
            }
    }

    private func fadeGuides() {
        Task {
            try? await Task.sleep(for: Self.guidesLinger)
            guard resizing == nil, drag?.row != nil || drag == nil else { return }
            guides = false
        }
    }

    private func reveal() {
        guard eventStore.opened?.new == true, let cardTop = eventStore.cardTop, let sketch = eventStore.sketch, !sketch.allDay,
              let day = shown.first(where: { Calendar.current.isDate($0, inSameDayAs: sketch.start) }) else { return }
        let bottom = gridTop + Self.edge + hours(sketch.end, in: day) * scaled - offset
        let over = bottom - (cardTop - Self.reveal)
        guard over > 0 else { return }
        let limit = 24 * scaled + 2 * Self.edge - viewport.height
        withAnimation(EventEditor.rise) { position.scrollTo(y: min(offset + over, limit)) }
    }

    private func handle(_ edge: EventDrag.Handle) -> some View {
        let above = edge == .start
        return Circle()
            .fill(.white)
            .stroke(drag?.tone.faint ?? .violet, lineWidth: 2)
            .frame(width: Self.handle, height: Self.handle)
            .frame(width: Self.handleTouch, height: Self.handleTouch, alignment: above ? .bottom : .top)
            .contentShape(.rect)
            .offset(y: (Self.handleTouch - Self.handle / 2) * (above ? -1 : 1))
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { value in pick(edge, from: value.startLocation, to: value.location) }
                .onEnded { _ in release() })
            .accessibilityLabel(edge == .start ? "Change start time" : "Change end time")
    }

    @ViewBuilder private func liftedBar(width: CGFloat, height: CGFloat, dates: [Date]) -> some View {
        let moved = drag.map { CalendarEvent(id: "", title: "", start: $0.start, end: $0.end, tone: $0.tone) }
        if let drag, drag.bar, let row = drag.row, let moved, let first = dates.firstIndex(where: moved.overlaps), let last = dates.lastIndex(where: moved.overlaps) {
            EventPill(title: row.label, tone: row.tone, chip: true, size: CGSize(width: width * CGFloat(last - first + 1) - 4, height: height))
                .scaleEffect(drag.lifted ? Self.lift : 1)
                .shadow(color: .black.opacity(Self.liftedShadow.opacity), radius: Self.liftedShadow.radius, y: Self.liftedShadow.y)
                .offset(x: width * CGFloat(first) + 2, y: CGFloat(drag.lane) * (height + 2))
                .animation(Self.snap, value: drag.days)
                .allowsHitTesting(false)
        }
    }

    private func held(_ state: UIGestureRecognizer.State, began: () -> Void, moved: () -> Void) {
        switch state {
        case .began:
            withAnimation(.spring(duration: 0.3, bounce: 0.3)) { began() }
        case .changed:
            moved()
        case .ended:
            release()
        default:
            withAnimation(Self.snap) { clear() }
        }
    }

    private func spot(_ point: CGPoint) -> (day: Date, hour: Double, fraction: Double) {
        let x = point.x - gutter
        let index = min(max(Int((x / column).rounded(.down)), 0), step - 1)
        return (shown[index], point.y / scaled, (x - CGFloat(index) * column - Self.inset(step)) / inner)
    }

    private func gridHold(at point: CGPoint) {
        guard drag == nil, eventStore.opened == nil else { return }
        let (day, hour, fraction) = spot(point)
        let time = EventDrag.time(on: day, hour: hour, calendar: .current)
        let hit = GridPage.slots(on: day, width: inner, scaled: scaled).last { slot in
            !slot.folded && slot.left <= fraction && fraction <= slot.left + slot.width
                && slot.top <= hour && hour <= max(slot.bottom, slot.top + Double(GridPage.shortest / scaled))
        }
        guard let hit else {
            let held = EventDrag.held(at: time, calendar: .current)
            drag = GridDrag(rule: EventDrag(start: held.start, end: held.end, handle: .end, at: time), origin: point)
            eventStore.sketch = EventStore.Sketch(start: held.start, end: held.end, allDay: false, tone: eventStore.homeTone)
            flipped = false
            guides = false
            Task { guides = true }
            pops += 1
            return
        }
        guard eventStore.editable(hit.event) else { return }
        drag = GridDrag(row: hit.event, rule: EventDrag(start: hit.event.start, end: hit.event.end, handle: .move, at: time),
                        origin: point, left: hit.left, width: hit.width)
        eventStore.lifted = hit.event
    }

    private func pick(_ handle: EventDrag.Handle, from start: CGPoint, to point: CGPoint) {
        guard var picked = drag else { return }
        if picked.selected {
            let (day, hour, _) = spot(start)
            picked.rule = EventDrag(start: picked.start, end: picked.end, handle: handle, at: EventDrag.time(on: day, hour: hour, calendar: .current))
            picked.selected = false
            picked.lifted = true
            drag = picked
        }
        trackGrid(point)
    }

    private func trackGrid(_ point: CGPoint) {
        guard var moving = drag, !moving.bar, moving.landing == nil else { return }
        moving.point = point
        let (day, hour, _) = spot(point)
        if moving.row == nil {
            let anchor = Calendar.current.startOfDay(for: moving.rule.start)
            let time = EventDrag.time(on: anchor, hour: hour, calendar: .current)
            if moving.swept || abs(point.y - moving.origin.y) > Self.sweepSlop {
                moving.swept = true
                let (start, end) = EventDrag.swept(from: moving.rule.start, to: time + EventDrag.slot / 2, calendar: .current)
                flipped = start < moving.rule.start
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

    private func pull(_ point: CGPoint) -> CGFloat {
        let seen = point.y - offset + Self.edge
        let up = min(max(1 - seen / Self.climbZone, 0), 1)
        let down = min(max(1 - (viewport.height - seen) / Self.climbZone, 0), 1)
        return down * down - up * up
    }

    private func climb(_ point: CGPoint) {
        let climbs = pull(point) != 0
        guard climbs != (climbing != nil) else { return }
        climbing?.cancel()
        climbing = climbs ? Task {
            while true {
                do { try await Task.sleep(for: Self.frame) } catch { return }
                guard let point = drag?.point else { continue }
                let limit = 24 * scaled + 2 * Self.edge - viewport.height
                let next = min(max(offset + pull(point) * Self.climbFastest, 0), limit)
                guard next != offset else { continue }
                let moved = next - offset
                offset = next
                position.scrollTo(y: next)
                trackGrid(CGPoint(x: point.x, y: point.y + moved))
            }
        } : nil
    }

    private func allDayHold(at point: CGPoint, bars: [AllDayRow.Bar], width: CGFloat, lane: CGFloat, collapsed: Bool, dates: [Date]) {
        guard drag == nil, eventStore.opened == nil else { return }
        let day = min(max(Int((point.x / width).rounded(.down)), 0), step - 1)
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
        guard var moving = drag, moving.bar, moving.row != nil, moving.landing == nil else { return }
        moving.point = point
        let day = min(max(Int((point.x / width).rounded(.down)), 0), step - 1)
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: moving.rule.start)
        let lead = calendar.dateComponents([.day], from: shown[0], to: first).day!
        let length = calendar.dateComponents([.day], from: first, to: moving.rule.end.addingTimeInterval(-1)).day! + 1
        moving.days = min(max(day - moving.grab + moving.turned, min(-lead, moving.turned)), max(step - length - lead, moving.turned))
        edge(point.x < 0 ? -1 : point.x > width * CGFloat(step) - Self.edgeZone ? 1 : 0, when: true)
        (moving.start, moving.end) = (shift(moving.rule.start, moving.days), shift(moving.rule.end, moving.days))
        drag = moving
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
        withAnimation(.smooth(duration: 0.35)) { selected = shift(selected, days) }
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
        paging?.task.cancel()
        paging = nil
        climbing?.cancel()
        climbing = nil
        guard var dropped = drag, dropped.landing == nil else { return }
        guard let row = dropped.row else {
            drag = nil
            settles += 1
            fadeGuides()
            Task {
                try? await Task.sleep(for: Self.opensAfter)
                guard eventStore.sketch != nil, eventStore.opened == nil else { return }
                if !eventStore.draft() { withAnimation(.easeOut(duration: 0.25)) { eventStore.sketch = nil } }
            }
            return
        }
        guard dropped.start != dropped.rule.start || dropped.end != dropped.rule.end else {
            if dropped.bar { return clear() }
            dropped.lifted = false
            dropped.selected = true
            drag = dropped
            return
        }
        dropped.lifted = false
        dropped.landing = .max
        drag = dropped
        eventStore.move(row, to: dropped.start, dropped.end) { stamp in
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
        guard let rule = drag?.rule else { return }
        withAnimation(Self.snap) {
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

    private func clear() {
        if let drag, drag.row == nil, eventStore.opened == nil {
            eventStore.sketch = nil
            guides = false
        }
        paging?.task.cancel()
        paging = nil
        climbing?.cancel()
        climbing = nil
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
    var landing: Int?

    @MainActor var tone: Tone { row?.tone ?? Tone(hex: eventStore.home?.backgroundColor) }

    init(row: CalendarEvent? = nil, rule: EventDrag, origin: CGPoint, left: Double = 0, width: Double = 1,
         bar: Bool = false, lane: Int = 0, grab: Int = 0, landing: Int? = nil) {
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
        self.landing = landing
    }
}

struct LongPress: UIGestureRecognizerRepresentable {
    static let press = 0.26

    var enabled = true
    let changed: (UIGestureRecognizer.State, CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = Self.press
        return hold
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        changed(recognizer.state, context.converter.localLocation)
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
    static let shortest: CGFloat = 15
    static let gap: CGFloat = 1.5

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
            let all = Self.slots(on: day, width: proxy.size.width, scaled: scaled).filter { $0.event != eventStore.lifted }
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
                foldLabel(fold, width: proxy.size.width)
                    .onTapGesture { open(day, fold.top) }
            }
        }
        .padding(.leading, TimeGrid.inset(step))
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .leading) {
            if step > 1 { Rectangle().fill(Color.gridLine).frame(width: TimeGrid.line) }
        }
        .overlay(alignment: .topLeading) { nowLine(day) }
    }

    private func foldLabel(_ fold: Fold, width: CGFloat) -> some View {
        let height = max((fold.bottom - fold.top) * scaled - 2 * Self.gap, Self.shortest)
        let shape = RoundedRectangle(cornerRadius: EventPill.radius(height), style: .continuous)
        return Text("+\(fold.count)")
            .font(.allo(EventPill.narrowPoints, weight: 700))
            .monospacedDigit()
            .foregroundStyle(Color.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.top, EventPill.narrowTop(height))
            .frame(width: max(0, width * fold.width - 2), height: height, alignment: .top)
            .background(Color.cardInk.opacity(0.06), in: shape)
            .background(Color.canvas, in: shape)
            .contentShape(.rect)
            .offset(x: width * fold.left, y: fold.top * scaled + Self.gap)
            .accessibilityElement()
            .accessibilityLabel("\(fold.count) more events")
            .accessibilityAddTraits(.isButton)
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

    static func slots(on day: Date, width: CGFloat, scaled: CGFloat) -> [Slot] {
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

struct Slot {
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
