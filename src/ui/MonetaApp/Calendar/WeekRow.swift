import Moneta
import SwiftUI

private let calendar = Calendar.autoupdatingCurrent

final class WeekRow: UIView {
    static let header: CGFloat = 40
    static let inset: CGFloat = 2
    static let gap: CGFloat = 3
    static let bar: CGFloat = 15
    static let more: CGFloat = 15
    private static let full: CGFloat = 157
    private static let divider: CGFloat = 1

    private struct Spot: Hashable {
        let key: CalendarEvent.Key
        let day: Int?
    }

    private let line = UIView()
    private let marks = (0..<7).map { _ in DayMark() }
    private let mores = (0..<7).map { _ in UILabel() }
    private var pills: [Spot: MonthPill] = [:]
    private var spare: [MonthPill] = []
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
            more.textColor = UIColor(Color.chipInk)
            more.font = .allo(11, weight: 700, digits: true)
            more.adjustsFontSizeToFitWidth = true
            more.minimumScaleFactor = 0.8
            more.backgroundColor = UIColor(Color.moreFill)
            more.clipsToBounds = true
            more.layer.cornerRadius = 4
            more.layer.cornerCurve = .continuous
            more.accessibilityTraits = .button
            addSubview(more)
        }
    }

    required init?(coder: NSCoder) { nil }

    func pill(at point: CGPoint) -> MonthPill? {
        pills.values.first { !$0.isHidden && $0.alpha > 0 && $0.frame.insetBy(dx: -Self.inset, dy: -Self.gap / 2).contains(point) }
    }

    func more(at point: CGPoint) -> UIView? {
        mores.first { !$0.isHidden && $0.frame.insetBy(dx: -Self.inset, dy: -Self.gap / 2).contains(point) }
    }

    func pill(showing id: String, at start: Date) -> MonthPill? {
        pills.values.first { !$0.isHidden && $0.event?.id == id && $0.event?.start == start }
    }

    func dim() {
        pills.values.forEach { $0.dim() }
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
        let fresh = week != self.week
        if fresh || stale { load(week) }
        frame = CGRect(x: 0, y: snapped, width: width * CGFloat(max(timed.count, 1)), height: height + nudge)
        line.frame = CGRect(x: 0, y: nudge, width: bounds.width, height: Self.divider)
        let compact = height < bounds.width * Self.full / 440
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
        let order = spots
        var index = 0
        var reachable: [[UIView]] = marks.prefix(timed.count).map { [$0] }
        func place(_ rect: CGRect, on day: Int, shown: Bool) {
            let item = pills[order[index]]!
            index += 1
            if shown || !item.isHidden { item.place(rect) }
            item.reveal(shown, compact: compact, animated: !fresh && item.settled)
            if shown { reachable[day].append(item) }
        }
        for bar in bars {
            place(CGRect(x: width * CGFloat(bar.first) + Self.inset, y: first + CGFloat(bar.lane) * pitch,
                         width: width * CGFloat(bar.last - bar.first + 1) - 2 * Self.inset, height: Self.bar), on: bar.first, shown: bar.lane < lanes)
        }
        var ends: [CGFloat] = []
        for (day, events) in timed.enumerated() {
            var y = first + CGFloat(used[day]) * pitch
            for slot in events.indices {
                place(CGRect(x: width * CGFloat(day) + Self.inset, y: y, width: chip, height: tall[day][slot]), on: day, shown: slot < shownTimed[day])
                if slot < shownTimed[day] { y += tall[day][slot] + Self.gap }
            }
            ends.append(y)
        }
        for (day, mark) in marks.enumerated() {
            mark.isHidden = day >= timed.count
            guard day < timed.count else {
                mores[day].isHidden = true
                continue
            }
            mark.place(CGRect(x: width * CGFloat(day), y: nudge, width: width, height: Self.header))
            let count = hidden[day]
            let frame = CGRect(x: width * CGFloat(day) + Self.inset, y: min(ends[day], bottom - Self.more), width: chip, height: Self.more)
            let full = "+\(count) more"
            let fits = full.size(withAttributes: [.font: mores[day].font!]).width <= frame.width - MonthPill.lead - Self.inset
            let indent = NSMutableParagraphStyle()
            indent.firstLineHeadIndent = MonthPill.lead
            mores[day].attributedText = count == 0 ? nil : NSAttributedString(string: fits ? full : "+\(count)", attributes: [.paragraphStyle: indent])
            mores[day].isHidden = count == 0
            mores[day].accessibilityLabel = "\(count) more event\(count == 1 ? "" : "s")"
            mores[day].frame = frame
            if count > 0 { reachable[day].append(mores[day]) }
        }
        accessibilityElements = reachable.flatMap(\.self)
    }

    private func load(_ week: Int) {
        stale = false
        self.week = week
        let data = withObservationTracking {
            let data = eventStore.monthWeek(week)
            let events = data.bars.map { $0.event } + data.timed.flatMap { $0 }
            return (dates: data.dates, timed: data.timed, bars: data.bars, events: events, done: events.map(\.done))
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.stale = true
                self?.superview?.setNeedsLayout()
            }
        }
        timed = data.timed
        bars = data.bars
        for (mark, date) in zip(marks, data.dates) { mark.show(date, numbered: date == data.dates.first) }
        let events = data.events
        let order = spots, wanted = Set(order)
        for (spot, pill) in pills where !wanted.contains(spot) {
            pills[spot] = nil
            pill.retire()
            spare.append(pill)
        }
        for (index, spot) in order.enumerated() {
            let pill = pills[spot] ?? spare.popLast() ?? MonthPill()
            if pill.superview == nil { insertSubview(pill, belowSubview: line) }
            pills[spot] = pill
            pill.show(events[index], done: data.done[index])
        }
    }

    private var spots: [Spot] {
        bars.map { Spot(key: $0.event.key, day: nil) } + timed.enumerated().flatMap { day, events in events.map { Spot(key: $0.key, day: day) } }
    }
}

private final class DayMark: PixelView {
    private static let circle: CGFloat = 28
    private static let size: CGFloat = 17
    private static let middle: CGFloat = 18

    private let circle = UIView()
    private let number = UILabel()
    private let other = UILabel()
    private let weekNumber = UILabel()

    init() {
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .button
        circle.layer.cornerRadius = Self.circle / 2
        circle.backgroundColor = UIColor(Color.violet)
        addSubview(circle)
        number.textAlignment = .center
        addSubview(number)
        for label in [other, weekNumber] {
            label.font = .allo(9, weight: 600, digits: true)
            label.textColor = UIColor(Color.muted)
            addSubview(label)
        }
    }

    required init?(coder: NSCoder) { nil }

    func show(_ date: Date, numbered: Bool) {
        let today = calendar.isDateInToday(date)
        let day = calendar.component(.day, from: date)
        number.text = day == 1 && !today ? date.formatted(.dateTime.month(.abbreviated).day()) : "\(day)"
        number.textColor = UIColor(today ? Color.white : Color.cardInk)
        number.font = .allo(Self.size, weight: today ? 700 : 600, digits: true)
        circle.isHidden = !today
        other.text = preferences.saved.otherCalendar.day(of: date)
        let week = numbered && preferences.saved.weekNumbers ? eventStore.weekStart.number(of: date) : nil
        weekNumber.text = week.map { "\($0)" }
        accessibilityLabel = (today ? "Today, " : "") + date.formatted(.dateTime.weekday(.wide).month(.wide).day()) + (week.map { ", week \($0)" } ?? "")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        circle.frame = snap(CGRect(x: (bounds.width - Self.circle) / 2, y: Self.middle - Self.circle / 2, width: Self.circle, height: Self.circle))
        let size = number.intrinsicContentSize
        let width = size.width + 2
        number.frame = snap(CGRect(x: (bounds.width - width) / 2, y: Self.middle - size.height / 2, width: width, height: size.height))
        let below = other.intrinsicContentSize
        other.frame = snap(CGRect(x: (bounds.width - below.width) / 2, y: bounds.height - below.height + 2, width: below.width, height: below.height))
        weekNumber.frame = snap(CGRect(origin: CGPoint(x: 3, y: 2), size: weekNumber.intrinsicContentSize))
    }
}

final class MonthPill: PixelView {
    static let radius: CGFloat = 4
    private static let fade = 0.25
    private static let side: CGFloat = 4
    static let barEdge: CGFloat = 3
    private static let barGap: CGFloat = 3
    static let lead = barEdge + Tone.barWidth + barGap
    private static let top: CGFloat = 2
    private static let bottom: CGFloat = 3
    private static let titleLines = 2
    static let title = UIFont.allo(11, weight: 700)
    private static let time = UIFont.allo(11, weight: 500, digits: true)

    static func height(of event: CalendarEvent, width: CGFloat) -> CGFloat {
        let lines = PillText.lines(of: event.label, font: title, width: width - barEdge - Tone.barWidth - barGap - side, most: titleLines).count
        return top + CGFloat(lines) * title.lineHeight + time.lineHeight + bottom
    }

    private let label = PillText()
    private let clock = UILabel()
    private let bar = UIView()
    private(set) var event: CalendarEvent?
    private var done = false
    private var showing = false
    private(set) var compact = false
    private(set) var settled = false

    init() {
        super.init(frame: .zero)
        alpha = 0
        isHidden = true
        layer.cornerCurve = .continuous
        layer.cornerRadius = Self.radius
        bar.layer.cornerCurve = .continuous
        clock.font = Self.time
        isAccessibilityElement = true
        accessibilityTraits = .button
        addSubview(label)
        addSubview(clock)
        addSubview(bar)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (pill: MonthPill, _) in pill.fill() }
    }

    required init?(coder: NSCoder) { nil }

    func show(_ event: CalendarEvent, done: Bool = false) {
        guard event != self.event || done != self.done else { return }
        self.event = event
        self.done = done
        fill()
        layer.borderWidth = event.answer == .needsAction ? Tone.outline : 0
        layer.borderColor = UIColor(event.tone.faint).cgColor
        bar.backgroundColor = UIColor(event.tone.faint)
        clock.textColor = UIColor(event.tone.ink).withAlphaComponent(0.6)
        clock.text = event.start.clock(in: .current, short: true)
        accessibilityLabel = event.label
        accessibilityValue = event.spoken + (done ? ", done" : "")
        dim()
        setNeedsLayout()
    }

    private func fill() {
        guard let event else { return }
        backgroundColor = switch event.answer {
        case .needsAction: UIColor(Color.canvas)
        case .tentative: UIColor(patternImage: event.tone.stripes(traitCollection.userInterfaceStyle == .dark ? .dark : .light))
        case .accepted, .declined: UIColor(event.tone.block)
        }
    }

    func dim() {
        if showing { alpha = visible }
    }

    private var visible: CGFloat {
        guard let event else { return 1 }
        return event.declined || done ? 0.5 : event.end <= .now ? CalendarEvent.over : 1
    }

    func retire() {
        reveal(false, compact: compact, animated: false)
        mask = nil
        event = nil
        settled = false
    }

    func reveal(_ on: Bool, compact: Bool, animated: Bool) {
        settled = true
        if compact != self.compact {
            self.compact = compact
            setNeedsLayout()
            if animated { UIView.transition(with: self, duration: Self.fade, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.layoutIfNeeded() } }
        }
        guard on != showing else { return }
        showing = on
        let alpha = on ? visible : 0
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
        let lead = Self.lead
        let room = max(0, width - lead - Self.side)
        let color = UIColor(event.tone.ink)
        let tall = label.show(event.label, font: Self.title, color: color, struck: event.declined || done, width: room, lines: single ? 1 : Self.titleLines)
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

class PixelView: UIView {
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
