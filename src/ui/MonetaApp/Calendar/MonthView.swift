import Moneta
import SwiftUI

private let calendar = Calendar.autoupdatingCurrent

struct MonthView: View {
    let selected: Date
    @Binding var shown: Date
    let open: (Date) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(preferences.saved.weekends ? eventStore.weekStart.week : eventStore.weekStart.week.filter(\.isWorkday), id: \.self) { day in
                    Text(day.letter)
                        .foregroundStyle(Color.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            .font(.allo(11, weight: 600))
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) { Hairline(color: .gridLine) }
            .accessibilityHidden(true)
            MonthGrid(selected: selected, shown: $shown, editing: eventStore.opened != nil, finger: todoStore.finger, dropped: todoStore.dropped?.id, open: open)
                .id(liveDesign.version)
                .ignoresSafeArea(edges: .bottom)
        }
        .hotReload()
    }
}

private struct MonthGrid: UIViewRepresentable {
    let selected: Date
    @Binding var shown: Date
    let editing: Bool
    let finger: CGPoint?
    let dropped: UUID?
    let open: (Date) -> Void

    func makeCoordinator() -> WeekScroller { WeekScroller() }

    func makeUIView(context: Context) -> WeekScroller { context.coordinator }

    func updateUIView(_ grid: WeekScroller, context: Context) { grid.update(self) }
}

struct DayEvents: View {
    private static let width: CGFloat = 260
    private static let shortest: CGFloat = 240
    private static let tallest: CGFloat = 360
    private static let row: CGFloat = 34

    let day: Date
    let open: (CalendarEvent) -> Void

    var body: some View {
        let events = eventStore.events(on: day).inDayOrder
        let height = min(CGFloat(events.count) * (Self.row + 4) - 4, Self.tallest)
        VStack(alignment: .leading, spacing: 10) {
            Text(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                .font(.allo(15, weight: 700))
                .foregroundStyle(Color.cardInk)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(events, id: \.key) { event in
                        Button { open(event) } label: {
                            EventBlock(event: event, chip: true, size: CGSize(width: Self.width, height: Self.row))
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(minHeight: min(height, Self.shortest), idealHeight: height, maxHeight: height)
        }
        .frame(width: Self.width)
        .padding(14)
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .hotReload()
    }
}

private final class WeekScroller: UIScrollView, UIScrollViewDelegate, UIPopoverPresentationControllerDelegate {
    private static let compactRow: CGFloat = 119 / 440
    private static let weeksShown: CGFloat = 4
    private static let edge: CGFloat = 56
    private static let scrollFastest: CGFloat = 480
    private static let hour = 9
    private static let ghostShadow = (opacity: Float(0.18), radius: 10.0, y: 6.0)

    private struct Making {
        let anchor: Date
        var day: Date
        var finger: CGPoint
        let tone: Tone
        var pills: [NewPill] = []
        var opened = false
        var editing = false

        var first: Date { min(anchor, day) }
        var last: Date { max(anchor, day) }
    }

    private struct Carry {
        let event: CalendarEvent
        var source: MonthPill
        let ghost: UIView
        let home: CGRect
        let grab: CGPoint
        let grabDay: Date
        var day: Date
        var finger: CGPoint
        var target: Date?
        var landing: Int?
    }

    private var parent: MonthGrid?
    private var seen: (selected: Date, shown: Date)?
    private var zoom: CGFloat = 1
    private var full = CGSize.zero
    private var flung = 0
    private var pinch: (zoom: CGFloat, offset: CGFloat, finger: CGFloat)?
    private var pinching = false
    private var placed = false
    private var visible: ClosedRange<Int>?
    private var rows: [Int: WeekRow] = [:]
    private var spare: [WeekRow] = []
    private var carry: Carry?
    private var making: Making?
    private var compact = false
    private var aimed: CGPoint?
    private var covered: MonthPill?
    private let spotlight = UIView()
    private var autoscroll: CADisplayLink?
    private var minutes: Task<Void, Never>?
    private let ticks = UISelectionFeedbackGenerator()
    private let thump = UIImpactFeedbackGenerator(style: .medium)
    private let soft = UIImpactFeedbackGenerator(style: .soft)

    init() {
        super.init(frame: .zero)
        delegate = self
        showsVerticalScrollIndicator = false
        scrollsToTop = false
        decelerationRate = .fast
        contentInsetAdjustmentBehavior = .never
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        hold.minimumPressDuration = LongPress.slow
        addGestureRecognizer(hold)
        spotlight.alpha = 0
        spotlight.isUserInteractionEnabled = false
        spotlight.layer.cornerRadius = 8
        spotlight.layer.cornerCurve = .continuous
        addSubview(spotlight)
    }

    required init?(coder: NSCoder) { nil }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        let sideways = recognizer === panGestureRecognizer && PanDelegate.isSideways(panGestureRecognizer.velocity(in: nil))
        return !sideways && super.gestureRecognizerShouldBegin(recognizer)
    }

    private var shortest: CGFloat { full.width * Self.compactRow }
    private var zooms: ClosedRange<CGFloat> { min(1, shortest / expanded)...1 }
    private var expanded: CGFloat { max(full.height / Self.weeksShown, shortest) }
    private var months: MonthRows { MonthRows(height: expanded * zoom) }
    private lazy var columnCount = columns(of: 0, step: 7).count
    private var column: CGFloat { bounds.width / CGFloat(columnCount) }

    func update(_ parent: MonthGrid) {
        self.parent = parent
        let now = (parent.selected, parent.shown)
        defer { seen = now }
        landed(eventStore.drawn.version)
        if parent.dropped == nil { uncover() }
        if todoStore.dropped?.ready(at: eventStore.drawn.version) == true { Task { [weak self] in self?.receive() } }
        if parent.finger != aimed {
            aimed = parent.finger
            Task { [weak self] in self?.aim() }
        }
        if !parent.editing, making?.editing == true { endMaking() }
        guard let seen, placed else { return }
        if now.0 != seen.selected { reveal(now.0) }
        if now.1 != seen.shown { reveal(now.1) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        minutes?.cancel()
        minutes = window == nil ? nil : Task { [weak self] in
            var today = calendar.startOfDay(for: .now)
            while true {
                try? await Task.sleep(for: .seconds(60 - Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)))
                guard !Task.isCancelled, let self else { return }
                for row in rows.values { row.dim() }
                guard !calendar.isDateInToday(today) else { continue }
                today = calendar.startOfDay(for: .now)
                for row in rows.values { row.restyle() }
                setNeedsLayout()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let parent, bounds.height > 0 else { return }
        fit()
        let months = months
        if contentSize != CGSize(width: bounds.width, height: months.total) {
            contentSize = CGSize(width: bounds.width, height: months.total)
        }
        if !placed {
            placed = true
            contentOffset.y = months.top(of: page(containing: parent.selected, step: 7))
        }
        let drawn = months.drawn(offset: contentOffset.y, viewport: bounds.height)
        let range = drawn.lowerBound - 2...drawn.upperBound + 2
        for (week, row) in rows where !range.contains(week) {
            rows[week] = nil
            row.isHidden = true
            spare.append(row)
        }
        for week in range {
            let row = rows[week] ?? spare.popLast() ?? WeekRow()
            if row.superview == nil { insertSubview(row, at: 0) }
            row.isHidden = false
            rows[week] = row
            row.show(week: week, top: months.top(of: week), height: months.height, width: column)
        }
        hideCarried()
    }

    private func hideCarried() {
        guard let carry, carry.source.event?.key != carry.event.key,
              let pill = rows.values.lazy.compactMap({ $0.pill(showing: carry.event.id, at: carry.event.start) }).first else { return }
        pill.mask = UIView()
        self.carry?.source = pill
    }

    private func fit() {
        guard bounds.size != full else { return }
        let row = placed ? contentOffset.y / months.height : 0
        full = bounds.size
        if !pinching { zoom = compact ? zooms.lowerBound : 1 }
        guard placed else { return }
        contentSize = CGSize(width: bounds.width, height: months.total)
        contentOffset.y = row * months.height
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        scrolled()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        flung = months.week(at: contentOffset.y + months.height / 2)
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        let months = months
        let reach = Int(Self.weeksShown)
        let week = min(max(months.week(at: targetContentOffset.pointee.y + months.height / 2), flung - reach), flung + reach)
        targetContentOffset.pointee.y = months.top(of: week)
    }

    private func scrolled() {
        guard let parent, placed, bounds.height > 0 else { return }
        let months = months
        let now = months.visible(offset: contentOffset.y, viewport: bounds.height)
        if now != visible {
            visible = now
            eventStore.look(at: DateInterval(start: start(of: now.lowerBound, step: 7), end: start(of: now.upperBound + 1, step: 7)))
        }
        guard !pinching else { return }
        let top = days(of: months.week(at: contentOffset.y + months.height / 2), step: 7)
        let day = top.first { calendar.isDate($0, inSameDayAs: parent.selected) } ?? top.first(where: calendar.isDateInToday) ?? top[6]
        if !calendar.isDate(parent.shown, equalTo: day, toGranularity: .month) { parent.shown = day }
    }

    private func day(at point: CGPoint) -> Date {
        columns(of: months.week(at: point.y), step: 7)[min(columnCount - 1, max(0, Int(point.x / column)))]
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: self)
        let row = rows.values.first { !$0.isHidden && $0.frame.contains(point) }
        if let row, let more = row.more(at: convert(point, to: row)) { return showAll(on: day(at: point), from: more) }
        guard let event = row?.pill(at: convert(point, to: row))?.event else { return parent?.open(day(at: point)) ?? () }
        eventStore.open(event)
    }

    private func showAll(on day: Date, from more: UIView) {
        var presenter = window?.rootViewController
        while let next = presenter?.presentedViewController { presenter = next }
        guard let presenter else { return }
        let list = UIHostingController(rootView: DayEvents(day: day) { [weak presenter] event in
            presenter?.dismiss(animated: true) { eventStore.open(event) }
        })
        list.sizingOptions = .preferredContentSize
        list.modalPresentationStyle = .popover
        list.overrideUserInterfaceStyle = traitCollection.userInterfaceStyle
        list.popoverPresentationController?.sourceView = more
        list.popoverPresentationController?.sourceRect = more.bounds
        list.popoverPresentationController?.delegate = self
        presenter.present(list, animated: true)
    }

    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }

    @objc private func held(_ hold: UILongPressGestureRecognizer) {
        let point = hold.location(in: self)
        switch hold.state {
        case .began: lift(at: point)
        case .changed: if making != nil { extend(to: point) } else { carryTo(point) }
        case .ended: if making != nil { madeIt() } else { drop() }
        default: if making != nil { endMaking() } else { putBack() }
        }
    }

    private func lift(at point: CGPoint) {
        guard carry == nil else { return }
        let row = rows.values.first { !$0.isHidden && $0.frame.contains(point) }
        guard let row, let pill = row.pill(at: convert(point, to: row)), let event = pill.event else {
            if eventStore.opened == nil, making == nil { startMaking(at: point) }
            return
        }
        guard eventStore.editable(event) else { return }
        thump.impactOccurred()
        let home = pill.convert(pill.bounds, to: self)
        let ghost = pill.snapshotView(afterScreenUpdates: false) ?? UIView()
        ghost.frame = home
        ghost.layer.shadowColor = UIColor.black.cgColor
        ghost.layer.shadowOpacity = Self.ghostShadow.opacity
        ghost.layer.shadowRadius = Self.ghostShadow.radius
        ghost.layer.shadowOffset = CGSize(width: 0, height: Self.ghostShadow.y)
        addSubview(ghost)
        pill.mask = UIView()
        let grabbed = day(at: point)
        carry = Carry(event: event, source: pill, ghost: ghost, home: home, grab: CGPoint(x: point.x - home.midX, y: point.y - home.midY),
                      grabDay: grabbed, day: grabbed, finger: point)
        ticks.prepare()
        UIView.animate(springDuration: 0.3, bounce: 0.3) { ghost.transform = CGAffineTransform(scaleX: TimeGrid.lift, y: TimeGrid.lift) }
    }

    private func carryTo(_ point: CGPoint) {
        guard var carry else { return }
        carry.finger = point
        carry.ghost.center = CGPoint(x: point.x - carry.grab.x, y: point.y - carry.grab.y)
        let target = day(at: point)
        if target != carry.day { ticks.selectionChanged() }
        carry.day = target
        self.carry = carry
        edgeScroll(near: point)
    }

    private func edgeScroll(near point: CGPoint) {
        let near = point.y - contentOffset.y < Self.edge || contentOffset.y + bounds.height - point.y < Self.edge
        if near, autoscroll == nil {
            let link = CADisplayLink(target: self, selector: #selector(scrollStep(_:)))
            link.add(to: .main, forMode: .common)
            autoscroll = link
        } else if !near {
            stopScrolling()
        }
    }

    @objc private func scrollStep(_ link: CADisplayLink) {
        guard let finger = todoFinger ?? carry?.finger ?? making?.finger else { return stopScrolling() }
        let up = min(max(1 - (finger.y - contentOffset.y) / Self.edge, 0), 1)
        let down = min(max(1 - (contentOffset.y + bounds.height - finger.y) / Self.edge, 0), 1)
        let frame = link.targetTimestamp - link.timestamp
        let y = min(max(contentOffset.y + (down * down - up * up) * Self.scrollFastest * frame, 0), contentSize.height - bounds.height)
        let moved = y - contentOffset.y
        contentOffset.y = y
        if todoStore.carried != nil { return aim() }
        if making != nil { extend(to: CGPoint(x: finger.x, y: finger.y + moved)) } else { carryTo(CGPoint(x: finger.x, y: finger.y + moved)) }
    }

    private func stopScrolling() {
        autoscroll?.invalidate()
        autoscroll = nil
    }

    private var todoFinger: CGPoint? {
        guard todoStore.carried != nil, let finger = todoStore.finger else { return nil }
        return convert(finger, from: nil)
    }

    private func aim() {
        guard let todo = todoStore.carried?.todo, eventStore.opened == nil, placed, let finger = todoFinger,
              bounds.contains(finger), finger.y < bounds.maxY else { return leave() }
        let week = months.week(at: finger.y)
        let index = min(max(Int(finger.x / column), 0), columnCount - 1)
        let cell = CGRect(x: column * CGFloat(index), y: months.top(of: week), width: column, height: months.height)
        todoStore.carried?.slot = convert(CGRect(x: cell.minX + WeekRow.inset, y: cell.minY + WeekRow.header,
                                                 width: column - 2 * WeekRow.inset, height: WeekRow.bar), to: nil)
        todoStore.carried?.clip = convert(bounds, to: nil)
        edgeScroll(near: finger)
        let time = eventStore.time(of: todo)
        let start = calendar.date(bySettingHour: time?.hour ?? Self.hour, minute: time?.minute ?? 0, second: 0, of: columns(of: week, step: 7)[index])!
        guard start != todoStore.carried?.start else { return }
        let tone = eventStore.homeTone
        todoStore.carried?.monthly = true
        todoStore.hover(from: start, to: start + eventStore.length(of: todo))
        light(cell.insetBy(dx: 1, dy: 1), tone: tone)
    }

    private func leave() {
        if carry == nil, making == nil { stopScrolling() }
        UIView.animate(withDuration: 0.15) { self.spotlight.alpha = 0 }
        todoStore.unhover()
    }

    private func light(_ cell: CGRect, tone: Tone) {
        sendSubviewToBack(spotlight)
        spotlight.backgroundColor = UIColor(tone.faint.opacity(0.14))
        if spotlight.alpha == 0 { spotlight.frame = cell }
        follow {
            self.spotlight.alpha = 1
            self.spotlight.frame = cell
        }
    }

    private func follow(_ changes: @escaping () -> Void) {
        UIViewPropertyAnimator(duration: 0.16, controlPoint1: CGPoint(x: 0.32, y: 0.72), controlPoint2: CGPoint(x: 0, y: 1), animations: changes).startAnimation()
    }

    private func receive() {
        guard var dropped = todoStore.dropped, dropped.monthly, dropped.ready(at: eventStore.drawn.version) else { return }
        dropped.landed = true
        for row in rows.values { row.restyle() }
        setNeedsLayout()
        layoutIfNeeded()
        if let event = dropped.drawn, let pill = rows.values.lazy.compactMap({ $0.pill(showing: event.id, at: event.start) }).first {
            uncover()
            covered = pill
            pill.mask = UIView()
            dropped.place = .slot(event)
            dropped.frame = pill.convert(pill.bounds, to: nil)
            dropped.compact = pill.compact
            dropped.covers = true
        }
        todoStore.dropped = dropped
    }

    private func uncover() {
        covered?.mask = nil
        covered = nil
    }

    private func drop() {
        stopScrolling()
        guard let carry, carry.target == nil else { return }
        let days = calendar.dateComponents([.day], from: carry.grabDay, to: carry.day).day!
        guard days != 0 else { return putBack() }
        let start = calendar.date(byAdding: .day, value: days, to: carry.event.start)!
        self.carry?.target = start
        let cell = CGRect(x: column * CGFloat(min(max(Int(carry.finger.x / column), 0), columnCount - 1)), y: carry.ghost.frame.minY,
                          width: column, height: carry.ghost.bounds.height)
        UIView.animate(springDuration: 0.3, bounce: 0) {
            carry.ghost.transform = .identity
            carry.ghost.center = CGPoint(x: cell.minX + carry.home.width / 2 + WeekRow.inset, y: cell.midY)
        }
        eventStore.move(carry.event, to: start, calendar.date(byAdding: .day, value: days, to: carry.event.end)!) { [weak self] stamp in
            guard let self, let stamp else { return self?.putBack() ?? () }
            self.carry?.landing = stamp
            landed(eventStore.drawn.version)
        }
    }

    private func landed(_ version: Int) {
        guard let carry, let landing = carry.landing, let target = carry.target, version >= landing else { return }
        self.carry?.landing = nil
        for row in rows.values { row.restyle() }
        setNeedsLayout()
        layoutIfNeeded()
        guard let moved = eventStore.landed(at: target), let pill = rows.values.lazy.compactMap({ $0.pill(showing: moved.id, at: target) }).first else { return finish() }
        pill.mask = UIView()
        UIView.animate(springDuration: 0.3, bounce: 0) {
            carry.ghost.frame = pill.convert(pill.bounds, to: self)
        } completion: { _ in
            pill.mask = nil
            self.finish()
        }
    }

    private func putBack() {
        stopScrolling()
        guard let carry else { return }
        UIView.animate(springDuration: 0.35, bounce: 0.2) {
            carry.ghost.transform = .identity
            carry.ghost.frame = carry.home
        } completion: { _ in
            self.finish()
        }
    }

    private func finish() {
        guard let carry else { return }
        self.carry = nil
        carry.ghost.removeFromSuperview()
        carry.source.mask = nil
        for row in rows.values { row.restyle() }
        setNeedsLayout()
    }

    private func startMaking(at point: CGPoint) {
        let anchor = calendar.startOfDay(for: day(at: point))
        let made = Making(anchor: anchor, day: anchor, finger: point, tone: eventStore.homeTone)
        making = made
        soft.impactOccurred()
        ticks.prepare()
        layoutMaking(animated: false)
        Task { if self.making != nil { eventStore.prepare() } }
        let still = UIAccessibility.isReduceMotionEnabled
        for pill in making!.pills {
            pill.alpha = 0
            pill.transform = still ? .identity : CGAffineTransform(scaleX: 0.4, y: 0.4)
            UIView.animate(springDuration: 0.42, bounce: 0.4) {
                pill.alpha = 1
                pill.transform = still ? .identity : CGAffineTransform(scaleX: TimeGrid.lift, y: TimeGrid.lift)
            }
        }
    }

    private func extend(to point: CGPoint) {
        guard var made = making, !made.opened else { return }
        made.finger = point
        let reached = calendar.startOfDay(for: day(at: point))
        let changed = reached != made.day
        made.day = reached
        making = made
        edgeScroll(near: point)
        guard changed else { return }
        ticks.selectionChanged()
        layoutMaking(animated: true)
    }

    private func layoutMaking(animated: Bool) {
        guard var made = making else { return }
        let first = made.first, last = made.last
        let months = months
        var bars: [CGRect] = []
        for week in page(containing: first, step: 7)...page(containing: last, step: 7) {
            let dates = columns(of: week, step: 7)
            let covered = dates.indices.filter { dates[$0] >= first && dates[$0] <= last }
            guard let lead = covered.first, let tail = covered.last else { continue }
            let top = months.top(of: week)
            bars.append(CGRect(x: column * CGFloat(lead) + WeekRow.inset, y: top + WeekRow.header, width: column * CGFloat(tail - lead + 1) - 2 * WeekRow.inset, height: WeekRow.bar))
        }
        while made.pills.count < bars.count {
            let pill = NewPill(tone: made.tone)
            addSubview(pill)
            made.pills.append(pill)
        }
        made.pills.forEach(bringSubviewToFront)
        made.pills.dropFirst(bars.count).forEach { $0.removeFromSuperview() }
        made.pills = Array(made.pills.prefix(bars.count))
        making = made
        let place = {
            for (pill, frame) in zip(made.pills, bars) { pill.bounds.size = frame.size; pill.center = CGPoint(x: frame.midX, y: frame.midY) }
        }
        guard animated else { return place() }
        follow(place)
    }

    private func madeIt() {
        stopScrolling()
        guard let made = making, !made.opened else { return }
        made.pills.forEach { $0.settle() }
        making?.opened = true
        guard eventStore.opened == nil else { return }
        eventStore.sketch = EventStore.Sketch(start: made.first, end: calendar.date(byAdding: .day, value: 1, to: made.last)!, allDay: true, tone: made.tone)
        if eventStore.draft() { making?.editing = true } else { endMaking() }
    }

    private func endMaking() {
        stopScrolling()
        guard let made = making else { return }
        making = nil
        eventStore.unprepare()
        made.pills.forEach { $0.removeFromSuperview() }
    }

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .began || gesture.state == .changed else { return settle() }
        if pinch == nil {
            setContentOffset(contentOffset, animated: false)
            panGestureRecognizer.isEnabled = false
        }
        let start = pinch ?? (zoom, contentOffset.y, gesture.location(in: self).y - contentOffset.y)
        pinch = start
        pinching = true
        zoom(to: Spring.rubberBand(start.zoom * gesture.scale, in: zooms), keeping: start)
    }

    private func zoom(to value: CGFloat, keeping start: (zoom: CGFloat, offset: CGFloat, finger: CGFloat)) {
        zoom = value
        contentSize = CGSize(width: bounds.width, height: months.total)
        contentOffset.y = MonthRows.offset(keeping: start.finger, from: start.offset, zoom: start.zoom, to: value)
        setNeedsLayout()
    }

    private func settle() {
        panGestureRecognizer.isEnabled = true
        guard let start = pinch else { return }
        pinch = nil
        let target = zoom > start.zoom ? zooms.upperBound : zoom < start.zoom ? zooms.lowerBound : start.zoom
        if zooms.lowerBound < 1 { compact = target < 1 }
        guard target != zoom else { return pinchEnded() }
        Spring(from: zoom, velocity: 0, to: target, start: .now, response: 0.45, damping: 1).run { [weak self] value in
            guard let self, pinch == nil else { return false }
            zoom(to: value, keeping: start)
            if value == target { pinchEnded() }
            return true
        }
    }

    private func pinchEnded() {
        pinching = false
        setNeedsLayout()
        scrolled()
    }

    private func reveal(_ date: Date) {
        let months = months
        let target = page(containing: date, step: 7)
        guard !months.visible(offset: contentOffset.y, viewport: bounds.height).contains(target) else { return }
        let y = months.top(of: target)
        if abs(y - contentOffset.y) < 3 * bounds.height {
            setContentOffset(CGPoint(x: 0, y: y), animated: true)
        } else {
            contentOffset.y = y
            alpha = 0
            UIView.animate(withDuration: 0.15, delay: 0, options: .curveEaseOut) { self.alpha = 1 }
        }
    }
}
