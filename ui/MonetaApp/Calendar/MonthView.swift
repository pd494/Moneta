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
                ForEach(Array("MTWTFSS".enumerated()), id: \.offset) { letter in
                    Text(String(letter.element))
                        .foregroundStyle(Color.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            .font(.allo(11, weight: 600))
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) { Color.gridLine.frame(height: 1) }
            MonthGrid(selected: selected, shown: $shown, editing: eventStore.opened != nil, open: open)
                .ignoresSafeArea(edges: .bottom)
        }
        .hotReload()
    }
}

private struct MonthGrid: UIViewRepresentable {
    let selected: Date
    @Binding var shown: Date
    let editing: Bool
    let open: (Date) -> Void

    func makeCoordinator() -> WeekScroller { WeekScroller() }

    func makeUIView(context: Context) -> WeekScroller { context.coordinator }

    func updateUIView(_ grid: WeekScroller, context: Context) { grid.update(self) }
}

private final class WeekScroller: UIScrollView, UIScrollViewDelegate {
    private static let compactRow: CGFloat = 119 / 440
    private static let weeksShown: CGFloat = 4
    private static let edge: CGFloat = 56
    private static let scrollFastest: CGFloat = 480
    private static let ghostShadow = (opacity: Float(0.18), radius: 10.0, y: 6.0)

    private struct Making {
        let anchor: Date
        var day: Date
        var finger: CGPoint
        let tone: Tone
        var pills: [UIView] = []
        var tints: [UIView] = []
        let tag: UILabel
        var opened = false
        var editing = false
    }

    private static let follow = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.32, y: 0.72), controlPoint2: CGPoint(x: 0, y: 1))
    private static let overshoot = CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1)

    private struct Carry {
        let event: CalendarEvent
        let source: MonthPill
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
    private var flung = 0
    private var pinch: (zoom: CGFloat, offset: CGFloat, finger: CGFloat)?
    private var pinching = false
    private var placed = false
    private var visible: ClosedRange<Int>?
    private var rows: [Int: Row] = [:]
    private var spare: [Row] = []
    private var carry: Carry?
    private var making: Making?
    private var autoscroll: CADisplayLink?
    private let ticks = UISelectionFeedbackGenerator()
    private let thump = UIImpactFeedbackGenerator(style: .medium)
    private let soft = UIImpactFeedbackGenerator(style: .soft)

    init() {
        super.init(frame: .zero)
        delegate = self
        showsVerticalScrollIndicator = false
        decelerationRate = .fast
        contentInsetAdjustmentBehavior = .never
        overrideUserInterfaceStyle = .light
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        hold.minimumPressDuration = LongPress.press
        addGestureRecognizer(hold)
    }

    required init?(coder: NSCoder) { nil }

    private var zooms: ClosedRange<CGFloat> { min(1, bounds.width * Self.compactRow / expanded)...1 }
    private var expanded: CGFloat { bounds.height / Self.weeksShown }
    private var months: MonthRows { MonthRows(height: expanded * zoom) }
    private var column: CGFloat { bounds.width / 7 }

    func update(_ parent: MonthGrid) {
        self.parent = parent
        let now = (parent.selected, parent.shown)
        defer { seen = now }
        landed(eventStore.drawn.version)
        if !parent.editing, making?.editing == true { endMaking() }
        guard let seen, placed else { return }
        if now.0 != seen.selected { reveal(now.0) }
        if now.1 != seen.shown { reveal(now.1) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let parent, bounds.height > 0 else { return }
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
            let row = rows[week] ?? spare.popLast() ?? Row()
            if row.superview == nil { insertSubview(row, at: 0) }
            row.isHidden = false
            rows[week] = row
            row.show(week: week, top: months.top(of: week), height: months.height, width: column)
        }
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
        guard let parent, bounds.height > 0 else { return }
        let months = months
        let now = months.visible(offset: contentOffset.y, viewport: bounds.height)
        if now != visible {
            visible = now
            eventStore.look(at: DateInterval(start: start(of: now.lowerBound, step: 7), end: start(of: now.upperBound + 1, step: 7)))
        }
        guard !pinching else { return }
        let thursday = days(of: months.week(at: contentOffset.y + bounds.height / 2), step: 7)[3]
        if !calendar.isDate(parent.shown, equalTo: thursday, toGranularity: .month) { parent.shown = thursday }
    }

    private func day(at point: CGPoint) -> Date {
        days(of: months.week(at: point.y), step: 7)[min(6, max(0, Int(point.x / column)))]
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: self)
        let row = rows.values.first { !$0.isHidden && $0.frame.contains(point) }
        guard let event = row?.pill(at: convert(point, to: row))?.event else { return parent?.open(day(at: point)) ?? () }
        eventStore.open(event)
    }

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
        guard let finger = carry?.finger ?? making?.finger else { return stopScrolling() }
        let up = min(max(1 - (finger.y - contentOffset.y) / Self.edge, 0), 1)
        let down = min(max(1 - (contentOffset.y + bounds.height - finger.y) / Self.edge, 0), 1)
        let frame = link.targetTimestamp - link.timestamp
        let y = min(max(contentOffset.y + (down * down - up * up) * Self.scrollFastest * frame, 0), contentSize.height - bounds.height)
        let moved = y - contentOffset.y
        contentOffset.y = y
        if making != nil { extend(to: CGPoint(x: finger.x, y: finger.y + moved)) } else { carryTo(CGPoint(x: finger.x, y: finger.y + moved)) }
    }

    private func stopScrolling() {
        autoscroll?.invalidate()
        autoscroll = nil
    }

    private func drop() {
        stopScrolling()
        guard let carry, carry.target == nil else { return }
        let days = calendar.dateComponents([.day], from: carry.grabDay, to: carry.day).day!
        guard days != 0 else { return putBack() }
        let start = calendar.date(byAdding: .day, value: days, to: carry.event.start)!
        self.carry?.target = start
        let cell = CGRect(x: column * CGFloat(min(max(Int(carry.finger.x / column), 0), 6)), y: carry.ghost.frame.minY,
                          width: column, height: carry.ghost.bounds.height)
        UIView.animate(springDuration: 0.3, bounce: 0) {
            carry.ghost.transform = .identity
            carry.ghost.center = CGPoint(x: cell.minX + carry.home.width / 2 + Row.inset, y: cell.midY)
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
        guard let pill = rows.values.lazy.compactMap({ $0.pill(showing: carry.event.id, at: target) }).first else { return finish() }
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
        let made = Making(anchor: anchor, day: anchor, finger: point, tone: eventStore.homeTone, tag: UILabel())
        made.tag.font = .allo(11.5, weight: 700, digits: true)
        made.tag.textColor = .white
        made.tag.textAlignment = .center
        made.tag.backgroundColor = UIColor(Color.cardInk)
        made.tag.layer.cornerRadius = 11
        made.tag.layer.masksToBounds = true
        made.tag.alpha = 0
        addSubview(made.tag)
        making = made
        soft.impactOccurred()
        ticks.prepare()
        layoutMaking(animated: false)
        let still = UIAccessibility.isReduceMotionEnabled
        for pill in making!.pills {
            pill.alpha = 0
            pill.transform = still ? .identity : CGAffineTransform(scaleX: 0.4, y: 0.4)
            UIView.animate(springDuration: 0.42, bounce: 0.4) {
                pill.alpha = 1
                pill.transform = still ? .identity : CGAffineTransform(scaleX: TimeGrid.lift, y: TimeGrid.lift)
            }
        }
        for tint in making!.tints { tint.alpha = 0 }
        UIView.animate(withDuration: 0.25) { self.making?.tints.forEach { $0.alpha = 1 } }
        made.tag.transform = still ? .identity : CGAffineTransform(translationX: -6, y: 0).scaledBy(x: 0.8, y: 0.8)
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0) {
            made.tag.alpha = 1
            made.tag.transform = .identity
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
        let first = min(made.anchor, made.day), last = max(made.anchor, made.day)
        let months = months
        var bars: [CGRect] = []
        var cells: [CGRect] = []
        for week in page(containing: first, step: 7)...page(containing: last, step: 7) {
            let dates = days(of: week, step: 7)
            let covered = dates.indices.filter { dates[$0] >= first && dates[$0] <= last }
            guard let lead = covered.first, let tail = covered.last else { continue }
            let top = months.top(of: week)
            bars.append(CGRect(x: column * CGFloat(lead) + Row.inset, y: top + Row.header, width: column * CGFloat(tail - lead + 1) - 2 * Row.inset, height: Row.bar))
            cells += covered.map { CGRect(x: column * CGFloat($0), y: top, width: column, height: months.height) }
        }
        while made.pills.count < bars.count { made.pills.append(newPill(made.tone, lifted: true)) }
        while made.tints.count < cells.count {
            let tint = UIView()
            tint.backgroundColor = UIColor(made.tone.faint.opacity(0.08))
            tint.isUserInteractionEnabled = false
            addSubview(tint)
            made.tints.append(tint)
        }
        made.pills.forEach(bringSubviewToFront)
        bringSubviewToFront(made.tag)
        made.pills.dropFirst(bars.count).forEach { $0.removeFromSuperview() }
        made.tints.dropFirst(cells.count).forEach { $0.removeFromSuperview() }
        made.pills = Array(made.pills.prefix(bars.count))
        made.tints = Array(made.tints.prefix(cells.count))
        let count = calendar.dateComponents([.day], from: first, to: last).day! + 1
        made.tag.text = count == 1 ? "1 day" : "\(count) days"
        let size = CGSize(width: made.tag.intrinsicContentSize.width + 16, height: 22)
        let end = bars.last ?? .zero
        let room = end.maxX + 4 + size.width <= bounds.width
        let x = room ? end.maxX + 4 : end.minX - 4 - size.width >= 0 ? end.minX - 4 - size.width : end.maxX - 8 - size.width
        making = made
        let place = {
            for (pill, frame) in zip(made.pills, bars) { pill.bounds.size = frame.size; pill.center = CGPoint(x: frame.midX, y: frame.midY) }
            for (tint, frame) in zip(made.tints, cells) { tint.frame = frame }
            made.tag.bounds.size = size
            made.tag.center = CGPoint(x: x + size.width / 2, y: end.midY)
        }
        guard animated else { return place() }
        let animator = UIViewPropertyAnimator(duration: 0.14, timingParameters: Self.follow)
        animator.addAnimations(place)
        animator.startAnimation()
    }

    private func newPill(_ tone: Tone, lifted: Bool) -> UIView {
        let pill = UIView()
        pill.isUserInteractionEnabled = false
        pill.backgroundColor = UIColor(tone.faint)
        pill.layer.cornerRadius = 6
        pill.layer.cornerCurve = .continuous
        pill.layer.shadowColor = UIColor(tone.faint).cgColor
        pill.layer.shadowOpacity = 0.45
        pill.layer.shadowRadius = 14
        pill.layer.shadowOffset = CGSize(width: 0, height: 10)
        let bar = UIView()
        bar.backgroundColor = UIColor.white.withAlphaComponent(0.7)
        bar.layer.cornerRadius = 1.25
        bar.frame = CGRect(x: 3, y: 3, width: 2.5, height: Row.bar - 6)
        bar.autoresizingMask = [.flexibleHeight]
        pill.addSubview(bar)
        let label = UILabel()
        label.text = "New event"
        label.font = .allo(11, weight: 650)
        label.textColor = .white
        label.frame = CGRect(x: 9, y: 0, width: 200, height: Row.bar)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pill.clipsToBounds = false
        let clip = UIView(frame: pill.bounds)
        clip.clipsToBounds = true
        clip.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        clip.addSubview(label)
        pill.addSubview(clip)
        addSubview(pill)
        return pill
    }

    private func madeIt() {
        stopScrolling()
        guard let made = making, !made.opened else { return }
        let first = min(made.anchor, made.day), last = max(made.anchor, made.day)
        let still = UIAccessibility.isReduceMotionEnabled
        for pill in made.pills {
            pill.transform = .identity
            if !still {
                let settle = CAKeyframeAnimation(keyPath: "transform.scale")
                settle.values = [TimeGrid.lift, 0.97, 1]
                settle.keyTimes = [0, 0.45, 1]
                settle.timingFunctions = [Self.overshoot, Self.overshoot]
                settle.duration = 0.5
                pill.layer.add(settle, forKey: "settle")
            }
            pill.layer.shadowOpacity = 0.33
            pill.layer.shadowRadius = 9
            pill.layer.shadowOffset = CGSize(width: 0, height: 6)
        }
        UIView.animate(withDuration: 0.2, delay: 0.25) {
            made.tints.forEach { $0.alpha = 0 }
            made.tag.alpha = 0
        }
        making?.opened = true
        Task {
            try? await Task.sleep(for: .milliseconds(140))
            guard making?.opened == true, eventStore.opened == nil else { return }
            eventStore.sketch = EventStore.Sketch(start: first, end: calendar.date(byAdding: .day, value: 1, to: last)!, allDay: true, tone: made.tone)
            if eventStore.draft() { making?.editing = true } else { endMaking() }
        }
    }

    private func endMaking() {
        stopScrolling()
        guard let made = making else { return }
        making = nil
        let views = made.pills + made.tints + [made.tag]
        UIView.animate(withDuration: 0.2) {
            views.forEach { $0.alpha = 0 }
        } completion: { _ in
            views.forEach { $0.removeFromSuperview() }
        }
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

private final class Row: UIView {
    static let header: CGFloat = 40
    static let inset: CGFloat = 2
    static let gap: CGFloat = 3
    static let bar: CGFloat = 15
    static let more: CGFloat = 13
    private static let full: CGFloat = 157
    private static let divider: CGFloat = 1

    private let line = UIView()
    private let marks = (0..<7).map { _ in DayMark() }
    private let mores = (0..<7).map { _ in UILabel() }
    private var pills: [MonthPill] = []
    private var week: Int?
    private var stale = false
    private var bars: [AllDayRow.Bar] = []
    private var timed: [[CalendarEvent]] = []
    private var laid: (week: Int, top: CGFloat, height: CGFloat, width: CGFloat)?

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        line.backgroundColor = UIColor(Color.gridLine)
        addSubview(line)
        marks.forEach(addSubview)
        for more in mores {
            more.textColor = UIColor(Color.muted)
            more.font = .allo(10, weight: 600, digits: true)
            more.adjustsFontSizeToFitWidth = true
            more.minimumScaleFactor = 0.8
            addSubview(more)
        }
    }

    required init?(coder: NSCoder) { nil }

    func pill(at point: CGPoint) -> MonthPill? {
        pills.last { !$0.isHidden && $0.alpha > 0 && $0.frame.insetBy(dx: -Self.inset, dy: -Self.gap / 2).contains(point) }
    }

    func pill(showing id: String, at start: Date) -> MonthPill? {
        pills.first { !$0.isHidden && $0.event?.id == id && $0.event?.start == start }
    }

    func restyle() {
        stale = true
    }

    func show(week: Int, top: CGFloat, height: CGFloat, width: CGFloat) {
        guard stale || laid?.week != week || laid?.top != top || laid?.height != height || laid?.width != width else { return }
        laid = (week, top, height, width)
        let scale = traitCollection.displayScale
        let snapped = (top * scale).rounded(.down) / scale
        let nudge = top - snapped
        frame = CGRect(x: 0, y: snapped, width: width * 7, height: height + nudge)
        line.frame = CGRect(x: 0, y: nudge, width: bounds.width, height: Self.divider)
        let fresh = week != self.week
        if fresh || stale { load(week) }
        let compact = height < width * 7 * Self.full / 440
        let chip = width - 2 * Self.inset
        let bottom = nudge + height - Self.gap
        let first = nudge + Self.header
        let pitch = Self.bar + Self.gap
        func heights(_ events: [CalendarEvent]) -> [CGFloat] {
            events.map { compact ? Self.bar : MonthPill.height(of: $0, width: chip) }
        }
        let tall = timed.map(heights)
        var lanes = AllDayRow.laneCount(bars)
        var used: [Int] = []
        var shownTimed: [Int] = []
        var hidden: [Int] = []
        repeat {
            let shownLanes = lanes
            used = timed.indices.map { day in
                bars.filter { $0.lane < shownLanes && $0.first <= day && day <= $0.last }.map { $0.lane + 1 }.max() ?? 0
            }
            shownTimed = timed.indices.map { day in
                var y = first + CGFloat(used[day]) * pitch
                var count = 0
                let overflow = bars.contains { $0.lane >= shownLanes && $0.first <= day && day <= $0.last }
                for (index, chipHeight) in tall[day].enumerated() {
                    let rest = overflow || index < tall[day].count - 1 ? Self.more : 0
                    guard y + chipHeight + rest <= bottom else { break }
                    y += chipHeight + Self.gap
                    count += 1
                }
                return count
            }
            hidden = timed.indices.map { day in
                bars.count { $0.lane >= shownLanes && $0.first <= day && day <= $0.last } + timed[day].count - shownTimed[day]
            }
            let crowded = timed.indices.contains { hidden[$0] > 0 && first + CGFloat(used[$0]) * pitch + Self.more > bottom }
            if crowded && lanes > 0 { lanes -= 1 } else { break }
        } while true
        var index = 0
        func place(_ rect: CGRect, shown: Bool) {
            let item = pills[index]
            index += 1
            if shown || !item.isHidden { item.place(rect) }
            item.reveal(shown, compact: compact, animated: !fresh)
        }
        for bar in bars {
            place(CGRect(x: width * CGFloat(bar.first) + Self.inset, y: first + CGFloat(bar.lane) * pitch,
                         width: width * CGFloat(bar.last - bar.first + 1) - 2 * Self.inset, height: Self.bar), shown: bar.lane < lanes)
        }
        var ends: [CGFloat] = []
        for (day, events) in timed.enumerated() {
            var y = first + CGFloat(used[day]) * pitch
            for slot in events.indices {
                place(CGRect(x: width * CGFloat(day) + Self.inset, y: y, width: chip, height: tall[day][slot]), shown: slot < shownTimed[day])
                if slot < shownTimed[day] { y += tall[day][slot] + Self.gap }
            }
            ends.append(y)
        }
        for (day, mark) in marks.enumerated() {
            mark.place(CGRect(x: width * CGFloat(day), y: nudge, width: width, height: Self.header))
            let count = hidden[day]
            let frame = CGRect(x: width * CGFloat(day) + Self.inset * 2, y: min(ends[day], bottom - Self.more), width: chip - Self.inset, height: Self.more)
            let full = "+\(count) more"
            mores[day].text = count == 0 ? nil : full.size(withAttributes: [.font: mores[day].font!]).width <= frame.width ? full : "+\(count)"
            mores[day].isHidden = count == 0
            mores[day].frame = frame
        }
    }

    private func load(_ week: Int) {
        stale = false
        self.week = week
        let data = withObservationTracking {
            eventStore.monthWeek(week)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.stale = true
                self?.superview?.setNeedsLayout()
            }
        }
        timed = data.timed
        bars = data.bars
        for (mark, date) in zip(marks, data.dates) { mark.show(date) }
        let events = bars.map { $0.event } + timed.flatMap { $0 }
        while pills.count < events.count {
            let pill = MonthPill()
            insertSubview(pill, belowSubview: line)
            pills.append(pill)
        }
        for (pill, event) in zip(pills, events) { pill.show(event) }
        for pill in pills.dropFirst(events.count) { pill.reveal(false, compact: false, animated: false) }
    }
}

private final class DayMark: PixelView {
    private static let circle: CGFloat = 28
    private static let size: CGFloat = 17
    private static let middle: CGFloat = 18

    private let circle = UIView()
    private let number = UILabel()

    init() {
        super.init(frame: .zero)
        circle.layer.cornerRadius = Self.circle / 2
        circle.backgroundColor = UIColor(Color.violet)
        addSubview(circle)
        addSubview(number)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ date: Date) {
        let today = calendar.isDateInToday(date)
        number.text = "\(calendar.component(.day, from: date))"
        number.textColor = UIColor(today ? Color.white : Color.cardInk)
        number.font = .allo(Self.size, weight: today ? 700 : 600, digits: true)
        circle.isHidden = !today
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        circle.frame = snap(CGRect(x: (bounds.width - Self.circle) / 2, y: Self.middle - Self.circle / 2, width: Self.circle, height: Self.circle))
        let size = number.intrinsicContentSize
        number.frame = snap(CGRect(x: (bounds.width - size.width) / 2, y: Self.middle - size.height / 2, width: size.width, height: size.height))
    }
}

private final class MonthPill: PixelView {
    private static let radius: CGFloat = 4
    private static let fade = 0.25
    private static let declined: CGFloat = 0.5
    private static let side: CGFloat = 4
    private static let barEdge: CGFloat = 3
    private static let barGap: CGFloat = 3
    private static let top: CGFloat = 2
    private static let bottom: CGFloat = 3
    private static let titleLines = 2
    private static let title = UIFont.allo(11, weight: 700)
    private static let time = UIFont.allo(10.5, weight: 500, digits: true)

    static func height(of event: CalendarEvent, width: CGFloat) -> CGFloat {
        let lines = PillText.lines(of: event.label, font: title, width: width - barEdge - Tone.barWidth - barGap - side, most: titleLines).count
        return top + CGFloat(lines) * title.lineHeight + time.lineHeight + bottom
    }

    private let label = PillText()
    private let clock = UILabel()
    private let bar = UIView()
    private(set) var event: CalendarEvent?
    private var showing = false
    private var compact = false

    init() {
        super.init(frame: .zero)
        alpha = 0
        isHidden = true
        layer.cornerCurve = .continuous
        layer.cornerRadius = Self.radius
        bar.layer.cornerCurve = .continuous
        clock.font = Self.time
        addSubview(label)
        addSubview(clock)
        addSubview(bar)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ event: CalendarEvent) {
        guard event != self.event else { return }
        self.event = event
        backgroundColor = UIColor(event.tone.block)
        bar.backgroundColor = UIColor(event.tone.faint)
        clock.textColor = UIColor(event.tone.ink.opacity(0.6))
        let minutes = calendar.component(.minute, from: event.start) != 0
        clock.text = event.start.formatted(minutes ? .dateTime.hour().minute() : .dateTime.hour())
        if showing { alpha = event.declined ? Self.declined : 1 }
        setNeedsLayout()
    }

    func reveal(_ on: Bool, compact: Bool, animated: Bool) {
        if compact != self.compact {
            self.compact = compact
            setNeedsLayout()
            UIView.transition(with: self, duration: Self.fade, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.layoutIfNeeded() }
        }
        guard on != showing else { return }
        showing = on
        let alpha: CGFloat = on ? event?.declined == true ? Self.declined : 1 : 0
        guard animated else {
            layer.removeAllAnimations()
            self.alpha = alpha
            transform = .identity
            isHidden = !on
            return
        }
        isHidden = false
        if on { transform = CGAffineTransform(scaleX: 0.96, y: 0.96) }
        UIView.animate(springDuration: on ? 0.25 : 0.18, bounce: 0, options: [.beginFromCurrentState]) {
            self.alpha = alpha
            self.transform = .identity
        } completion: { _ in
            if !self.showing { self.isHidden = true }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let event else { return }
        let width = exact.width
        let single = event.inAllDayRow || compact
        clock.isHidden = single
        let stripe = barHeight(exact.height)
        bar.frame = snap(CGRect(x: Self.barEdge, y: (exact.height - stripe) / 2, width: Tone.barWidth, height: stripe))
        bar.layer.cornerRadius = Tone.barWidth / 2
        let lead = Self.barEdge + Tone.barWidth + Self.barGap
        let room = max(0, width - lead - Self.side)
        let color = UIColor(event.tone.ink)
        let tall = label.show(event.label, font: Self.title, color: color, struck: event.declined, width: room, lines: single ? 1 : Self.titleLines)
        let y = single ? (exact.height - tall) / 2 : Self.top
        label.frame = CGRect(origin: snap(CGRect(x: lead, y: y, width: 0, height: 0)).origin, size: CGSize(width: room + 1, height: tall))
        clock.frame = snap(CGRect(x: lead, y: Self.top + tall, width: room, height: Self.time.lineHeight))
    }
}

private final class PillText: UIView {
    private var lines: [CTLine] = []
    private var font = UIFont.systemFont(ofSize: 10)
    private var color = UIColor.black
    private var struck = false

    init() {
        super.init(frame: .zero)
        isOpaque = false
        contentMode = .topLeft
    }

    required init?(coder: NSCoder) { nil }

    static func lines(of text: String, font: UIFont, width: CGFloat, most: Int) -> [CFRange] {
        let string = text as NSString
        let setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        var ranges: [CFRange] = []
        var start = 0
        while start < string.length && ranges.count < most {
            var end = ranges.count == most - 1 ? string.length : start + CTTypesetterSuggestLineBreak(setter, start, width)
            let space = CharacterSet.whitespacesAndNewlines
            if end < string.length, let before = Unicode.Scalar(string.character(at: end - 1)), let after = Unicode.Scalar(string.character(at: end)),
               !space.contains(before), !space.contains(after) {
                end = string.length
            }
            ranges.append(CFRange(location: start, length: end - start))
            start = end
        }
        return ranges
    }

    func show(_ text: String, font: UIFont, color: UIColor, struck: Bool, width: CGFloat, lines count: Int) -> CGFloat {
        self.font = font
        self.color = color
        self.struck = struck
        let attributes: [NSAttributedString.Key: Any] = [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
        let setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        lines = Self.lines(of: text, font: font, width: width, most: count).map { range in
            let line = CTTypesetterCreateLine(setter, range)
            let fits = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line) <= width
            return fits ? line : truncate(line, width: width, attributes: attributes)
        }
        setNeedsDisplay()
        return CGFloat(lines.count) * pitch
    }

    private func truncate(_ line: CTLine, width: CGFloat, attributes: [NSAttributedString.Key: Any]) -> CTLine {
        func cut(_ attributes: [NSAttributedString.Key: Any]) -> CTLine {
            CTLineCreateTruncatedLine(line, width, .end, CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: attributes))) ?? line
        }
        let plain = cut(attributes)
        let runs = CTLineGetGlyphRuns(plain) as! [CTRun]
        guard runs.count > 1, let font = (CTRunGetAttributes(runs[runs.count - 2]) as? [NSAttributedString.Key: Any])?[.font] else { return plain }
        return cut(attributes.merging([.font: font]) { $1 })
    }

    private var pitch: CGFloat {
        let scale = traitCollection.displayScale
        return (font.lineHeight * scale).rounded(.up) / scale
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let scale = traitCollection.displayScale
        context.textMatrix = .identity
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(color.cgColor)
        for (index, line) in lines.enumerated() {
            let baseline = ((font.ascender + CGFloat(index) * pitch) * scale).rounded() / scale
            context.textPosition = CGPoint(x: 0, y: -baseline)
            CTLineDraw(line, context)
            if struck {
                let width = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
                context.fill(CGRect(x: 0, y: -baseline + font.xHeight / 2, width: width, height: max(1 / scale, font.lineHeight / 16)))
            }
        }
    }
}

private class PixelView: UIView {
    private var shift = CGPoint.zero
    private(set) var exact = CGSize.zero

    func place(_ rect: CGRect) {
        exact = rect.size
        let snapped = snap(rect, from: .zero)
        shift = CGPoint(x: rect.minX - snapped.minX, y: rect.minY - snapped.minY)
        frame = snapped
    }

    func snap(_ rect: CGRect) -> CGRect {
        snap(rect, from: shift)
    }

    private func snap(_ rect: CGRect, from shift: CGPoint) -> CGRect {
        let scale = traitCollection.displayScale
        let edges = [rect.minX + shift.x, rect.minY + shift.y, rect.maxX + shift.x, rect.maxY + shift.y].map { ($0 * scale).rounded() / scale }
        return CGRect(x: edges[0], y: edges[1], width: edges[2] - edges[0], height: edges[3] - edges[1])
    }
}
