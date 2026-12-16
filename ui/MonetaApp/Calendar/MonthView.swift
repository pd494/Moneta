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
                        .frame(maxWidth: .infinity)
                }
            }
            .font(.allo(11, weight: 600))
            .foregroundStyle(Color.muted)
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) { Color.gridLine.frame(height: 1) }
            MonthGrid(selected: selected, shown: $shown, open: open)
                .background {
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { weekday in
                            Color.clear.overlay(alignment: .leading) {
                                if weekday > 0 { Color.gridLine.frame(width: 1) }
                            }
                        }
                    }
                }
                .ignoresSafeArea(edges: .bottom)
        }
        .hotReload()
    }
}

private struct MonthGrid: UIViewRepresentable {
    let selected: Date
    @Binding var shown: Date
    let open: (Date) -> Void

    func makeCoordinator() -> WeekScroller { WeekScroller() }

    func makeUIView(context: Context) -> WeekScroller { context.coordinator }

    func updateUIView(_ grid: WeekScroller, context: Context) { grid.update(self) }
}

private final class WeekScroller: UIScrollView, UIScrollViewDelegate {
    private static let deepestZoom: CGFloat = 7 / 4

    private var parent: MonthGrid?
    private var seen: (selected: Date, shown: Date)?
    private var zoom: CGFloat = 1
    private var pinch: (zoom: CGFloat, offset: CGFloat, finger: CGFloat)?
    private var pinching = false
    private var placed = false
    private var visible: ClosedRange<Int>?
    private var rows: [Int: Row] = [:]
    private var spare: [Row] = []

    init() {
        super.init(frame: .zero)
        delegate = self
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        overrideUserInterfaceStyle = .light
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { nil }

    private var months: MonthRows { MonthRows(height: bounds.height / 7 * zoom) }

    func update(_ parent: MonthGrid) {
        self.parent = parent
        let now = (parent.selected, parent.shown)
        defer { seen = now }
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
            contentOffset.y = months.top(of: page(containing: parent.selected, step: 7) - 1)
        }
        let drawn = months.drawn(offset: contentOffset.y, viewport: bounds.height)
        let range = drawn.lowerBound - 2...drawn.upperBound + 2
        for (week, row) in rows where !range.contains(week) {
            rows[week] = nil
            row.isHidden = true
            spare.append(row)
        }
        let pill = Self.pill(at: zoom)
        for week in range {
            let row = rows[week] ?? spare.popLast() ?? Row()
            if row.superview == nil { addSubview(row) }
            row.isHidden = false
            rows[week] = row
            row.show(week: week, top: months.top(of: week), height: months.height, width: bounds.width / 7, pill: pill)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        scrolled()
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

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: self)
        parent?.open(days(of: months.week(at: point.y), step: 7)[min(6, Int(point.x / (bounds.width / 7)))])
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
        zoom(to: Spring.rubberBand(start.zoom * gesture.scale, in: 1...Self.deepestZoom), keeping: start)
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
        let target = min(max(zoom, 1), Self.deepestZoom)
        guard target != zoom else { return pinchEnded() }
        Spring(from: zoom, velocity: 0, to: target, start: .now, response: 0.35, damping: 1).run { [weak self] value in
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
        let y = months.top(of: target - 1)
        if abs(y - contentOffset.y) < 3 * bounds.height {
            setContentOffset(CGPoint(x: 0, y: y), animated: true)
        } else {
            contentOffset.y = y
            alpha = 0
            UIView.animate(withDuration: 0.15, delay: 0, options: .curveEaseOut) { self.alpha = 1 }
        }
    }

    private static func pill(at zoom: CGFloat) -> CGFloat {
        16 + 16 * (min(max(zoom, 1), deepestZoom) - 1) / (deepestZoom - 1)
    }
}

private final class Row: UIView {
    static let mark: CGFloat = 17
    private static let gap: CGFloat = 2

    private let line = UIView()
    private let marks = (0..<7).map { _ in DayMark() }
    private let mores = (0..<7).map { _ in UILabel() }
    private var pills: [MonthPill] = []
    private var week: Int?
    private var stale = false
    private var bars: [AllDayRow.Bar] = []
    private var timed: [[CalendarEvent]] = []
    private var laid: (week: Int, top: CGFloat, height: CGFloat, width: CGFloat, pill: CGFloat)?

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        line.backgroundColor = UIColor(Color.gridLine)
        addSubview(line)
        marks.forEach(addSubview)
        for more in mores {
            more.textColor = UIColor(Color.muted)
            more.font = .allo(11, weight: 600, digits: true)
            more.adjustsFontSizeToFitWidth = true
            more.minimumScaleFactor = 0.8
            addSubview(more)
        }
    }

    required init?(coder: NSCoder) { nil }

    func show(week: Int, top: CGFloat, height: CGFloat, width: CGFloat, pill: CGFloat) {
        guard stale || laid?.week != week || laid?.top != top || laid?.height != height || laid?.width != width || laid?.pill != pill else { return }
        laid = (week, top, height, width, pill)
        let scale = traitCollection.displayScale
        let snapped = (top * scale).rounded(.down) / scale
        let nudge = top - snapped
        frame = CGRect(x: 0, y: snapped, width: width * 7, height: height + nudge)
        line.frame = CGRect(x: 0, y: nudge + ((height - 1) * scale).rounded() / scale, width: bounds.width, height: 1)
        let fresh = week != self.week
        if fresh || stale { load(week) }
        let fit = max(0, Int((height - Self.mark) / (pill + Self.gap)))
        var lanes = min(AllDayRow.laneCount(bars), fit)
        var used: [Int] = []
        var hidden: [Int] = []
        repeat {
            let shownLanes = lanes
            used = timed.indices.map { day in
                bars.filter { $0.lane < shownLanes && $0.first <= day && day <= $0.last }.map { $0.lane + 1 }.max() ?? 0
            }
            hidden = timed.indices.map { day in
                bars.count { $0.lane >= shownLanes && $0.first <= day && day <= $0.last } + max(0, timed[day].count - (fit - used[day]))
            }
            if timed.indices.contains(where: { hidden[$0] > 0 && used[$0] >= fit }) && lanes > 0 { lanes -= 1 } else { break }
        } while true
        let room = timed.indices.map { hidden[$0] > 0 ? fit - used[$0] - 1 : fit - used[$0] }
        func cell(_ first: Int, _ span: Int, _ slot: Int) -> CGRect {
            CGRect(x: width * CGFloat(first) + Self.gap, y: nudge + Self.mark + Self.gap + CGFloat(slot) * (pill + Self.gap),
                   width: width * CGFloat(span) - 2 * Self.gap, height: pill)
        }
        var index = 0
        func place(_ first: Int, _ span: Int, _ slot: Int, shown: Bool) {
            let item = pills[index]
            index += 1
            if shown || !item.isHidden { item.place(cell(first, span, slot)) }
            item.reveal(shown, animated: !fresh)
        }
        for bar in bars {
            place(bar.first, bar.last - bar.first + 1, bar.lane, shown: bar.lane < lanes)
        }
        for (day, events) in timed.enumerated() {
            for slot in events.indices { place(day, 1, used[day] + slot, shown: slot < room[day]) }
        }
        for (day, mark) in marks.enumerated() {
            mark.place(CGRect(x: width * CGFloat(day), y: nudge, width: width, height: Self.mark))
            let count = bars.count { $0.lane >= lanes && $0.first <= day && day <= $0.last } + max(0, timed[day].count - max(0, room[day]))
            let frame = cell(day, 1, fit - 1).insetBy(dx: Self.gap, dy: 0)
            let full = "+\(count) more"
            mores[day].text = count == 0 ? nil : full.size(withAttributes: [.font: mores[day].font!]).width <= frame.width ? full : "+\(count)"
            mores[day].isHidden = count == 0 || fit == 0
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
        for pill in pills.dropFirst(events.count) { pill.reveal(false, animated: false) }
    }
}

private final class DayMark: PixelView {
    private let circle = UIView()
    private let number = UILabel()
    private let month = UILabel()
    private var round = false

    init() {
        super.init(frame: .zero)
        circle.layer.cornerRadius = Row.mark / 2
        month.textColor = UIColor(Color.nowLine)
        for label in [number, month] {
            label.font = .allo(11, weight: 600, digits: true)
            addSubview(label)
        }
        insertSubview(circle, at: 0)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ date: Date) {
        let today = calendar.isDateInToday(date)
        let first = !today && isFirstOfMonth(date)
        round = today || first
        number.text = "\(calendar.component(.day, from: date))"
        number.textColor = UIColor(today ? Color.white : first ? Color.nowLine : Color.cardInk)
        circle.isHidden = !round
        circle.backgroundColor = UIColor(today ? Color.violet : Color.firstDay)
        month.text = first ? date.formatted(.dateTime.month(.abbreviated)) : nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = Row.mark
        circle.frame = snap(CGRect(x: 2, y: 0, width: height, height: height))
        func place(_ label: UILabel, _ x: (CGFloat) -> CGFloat) {
            let size = label.intrinsicContentSize
            label.frame = snap(CGRect(x: x(size.width), y: (height - size.height) / 2, width: size.width, height: size.height))
        }
        place(number) { round ? 2 + (height - $0) / 2 : 5 }
        place(month) { _ in 21 }
        month.frame.size.width = min(month.frame.width, max(0, bounds.width - month.frame.minX - 2))
    }
}

private final class MonthPill: PixelView {
    private let bar = UIView()
    private let label = PillText()
    private var event: CalendarEvent?
    private var text: (width: CGFloat, points: CGFloat, lines: Int, height: CGFloat)?
    private var showing = false

    init() {
        super.init(frame: .zero)
        alpha = 0
        isHidden = true
        layer.cornerCurve = .continuous
        addSubview(bar)
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ event: CalendarEvent) {
        guard event != self.event else { return }
        self.event = event
        text = nil
        backgroundColor = UIColor(event.tone.fill)
        bar.backgroundColor = UIColor(event.tone.faint)
        if showing { alpha = event.declined ? 0.5 : 1 }
        setNeedsLayout()
    }

    func reveal(_ on: Bool, animated: Bool) {
        guard on != showing else { return }
        showing = on
        let alpha: CGFloat = on ? event?.declined == true ? 0.5 : 1 : 0
        guard animated else {
            layer.removeAllAnimations()
            self.alpha = alpha
            isHidden = !on
            return
        }
        isHidden = false
        UIView.animate(withDuration: on ? 0.15 : 0.12, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.alpha = alpha
        } completion: { _ in
            if !self.showing { self.isHidden = true }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let event else { return }
        let (width, height) = (exact.width, exact.height)
        let narrow = width < 80
        let (points, top, lines) = EventPill.text(exact)
        layer.cornerRadius = EventPill.radius(height)
        let bar = barHeight(height)
        self.bar.frame = snap(CGRect(x: Grid.edge, y: (height - bar) / 2, width: 2.25, height: bar))
        self.bar.layer.cornerRadius = self.bar.bounds.width / 2
        let left = Grid.edge + (narrow ? EventPill.narrowBar : Grid.bar)
        let room = width - left - (narrow ? EventPill.narrowTrail : Grid.trail + 4)
        if text?.width != room || text?.points != points || text?.lines != lines {
            let tall = label.show(event.label, font: .allo(points, weight: 600), color: UIColor(event.tone.ink), struck: event.declined, width: room, lines: lines)
            text = (room, points, lines, tall)
        }
        let origin = snap(CGRect(x: left, y: top, width: 0, height: 0)).origin
        label.frame = CGRect(origin: origin, size: CGSize(width: room + 1, height: text?.height ?? 0))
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

    func show(_ text: String, font: UIFont, color: UIColor, struck: Bool, width: CGFloat, lines count: Int) -> CGFloat {
        self.font = font
        self.color = color
        self.struck = struck
        let attributes: [NSAttributedString.Key: Any] = [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
        let string = NSAttributedString(string: text, attributes: attributes)
        let setter = CTTypesetterCreateWithAttributedString(string)
        lines = []
        var start = 0
        while start < string.length && lines.count < count {
            let last = lines.count == count - 1
            let end = last ? string.length : start + CTTypesetterSuggestLineBreak(setter, start, width)
            let line = CTTypesetterCreateLine(setter, CFRange(location: start, length: end - start))
            let fits = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line) <= width
            lines.append(fits ? line : truncate(line, width: width, attributes: attributes))
            start = end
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
