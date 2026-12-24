import SwiftUI

struct DayFrame {
    static let start = 9
    static let rows = 11
    static let gap: CGFloat = 3.5
    static let header: CGFloat = 62
    static let top: CGFloat = 11
    static let above = -1.0
    static let below = Double(rows) + 0.5
    static let labelWidth: CGFloat = 30
    static let inset: CGFloat = 14

    let size: CGSize
    let cal: CGRect
    let rowHeight: CGFloat

    init(_ size: CGSize) {
        self.size = size
        cal = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.125, dy: 14 + size.height * 0.052)
        rowHeight = (cal.height - Self.header - 8) / CGFloat(Self.rows)
    }

    var eventX: CGFloat { Self.inset + Self.labelWidth + 8 }
    var eventWidth: CGFloat { cal.width - Self.inset - eventX }
    func blockHeight(_ duration: String) -> CGFloat { rect(0, duration).height }

    func rect(_ row: Int, _ duration: String) -> CGRect {
        let span = max(hours(duration), 0.5)
        return CGRect(x: eventX, y: line(Double(row)), width: eventWidth, height: rowHeight * span)
            .insetBy(dx: 0, dy: span < 0.75 ? 1.5 : Self.gap)
    }

    func line(_ row: Double) -> CGFloat { row == Self.above ? -18 : Self.header + CGFloat(row) * rowHeight }

    func row(at point: CGPoint) -> Int? {
        let x = point.x - cal.minX, y = point.y - cal.minY - Self.header
        guard x >= eventX, x <= cal.width - Self.inset, y >= 0 else { return nil }
        let row = Int(y / rowHeight)
        return row < Self.rows ? row : nil
    }

    func point(_ x: CGFloat, _ row: Double) -> CGPoint {
        CGPoint(x: cal.minX + x * cal.width, y: cal.minY + line(row))
    }

    func slot(_ row: Int, _ duration: String) -> CGPoint {
        let rect = rect(row, duration)
        return CGPoint(x: cal.minX + rect.midX, y: cal.minY + rect.midY)
    }

    static func nowRow(_ date: Date) -> Double {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Double((parts.hour ?? 0) - start) + Double(parts.minute ?? 0) / 60
    }

    var blocked: Set<Int> { Set(dayEvents.map(\.row)) }

    func clear(_ row: Double, leading: Bool, taken: Set<Int>, now: Double) -> Bool {
        let y = line(row)
        var busy = taken.map { line(Double($0)) + Self.gap..<line(Double($0 + 1)) - Self.gap }
        busy.append(Self.top..<Self.header - 12)
        if leading {
            busy += (0..<Self.rows).map { line(Double($0)) - 7..<line(Double($0)) + 7 }
            if (0...Double(Self.rows)).contains(now) { busy.append(line(now) - 9..<line(now) + 9) }
        }
        return !busy.contains { $0.overlaps(y - 21..<y + 21) }
    }
}

struct DayEvent {
    let title: String
    let row: Int
    let tone: Tone
    let duration: String
}

let dayEvents = [
    DayEvent(title: "Standup", row: 0, tone: .blue, duration: "30m"),
    DayEvent(title: "Design review", row: 3, tone: .yellow, duration: "1h"),
    DayEvent(title: "Focus time", row: 5, tone: .green, duration: "45m"),
    DayEvent(title: "Dinner with Ana", row: 10, tone: .blue, duration: "1h"),
]

func hours(_ duration: String) -> Double {
    let value = Double(duration.dropLast()) ?? 1
    return duration.hasSuffix("m") ? value / 60 : value
}

func twelve(_ hour: Int) -> Int { hour % 12 == 0 ? 12 : hour % 12 }

func hourLabel(_ row: Int) -> String {
    let hour = (DayFrame.start + row + 24) % 24
    return "\(twelve(hour)) \(hour < 12 ? "AM" : "PM")"
}

struct DayCalendar: View {
    let frame: DayFrame
    let hover: Int?
    let length: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.white)
                .shadow(color: .black.opacity(0.18), radius: 30, y: 16)
            WeekHeader(column: frame.eventX - DayFrame.inset)
                .frame(width: frame.cal.width - DayFrame.inset * 2, height: 36)
                .offset(x: DayFrame.inset, y: DayFrame.top)
            Rectangle()
                .fill(Color.cardInk.opacity(0.08))
                .frame(width: frame.eventWidth, height: 0.5)
                .offset(x: frame.eventX, y: DayFrame.header - 13)
            ForEach(0...DayFrame.rows, id: \.self) { index in
                Rectangle()
                    .fill(Color.cardInk.opacity(0.06))
                    .frame(width: frame.eventWidth, height: 0.5)
                    .offset(x: frame.eventX, y: frame.line(Double(index)))
            }
            ForEach(dayEvents, id: \.title) { event in
                EventPill(title: event.title, tone: event.tone, detail: event.duration, size: frame.rect(event.row, event.duration).size)
                    .slot(event.row, event.duration, in: frame)
            }
            clock
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.violet.opacity(0.1))
                .strokeBorder(Color.violet.opacity(0.6), lineWidth: 1.5)
                .slot(hover ?? 0, length, in: frame)
                .opacity(hover == nil ? 0 : 1)
                .animation(.spring(duration: 0.22, bounce: 0.15), value: hover)
        }
        .frame(width: frame.cal.width, height: frame.cal.height, alignment: .topLeading)
        .position(x: frame.cal.midX, y: frame.cal.midY)
        .hotReload()
    }

    private var clock: some View {
        TimelineView(.everyMinute) { timeline in
            let now = DayFrame.nowRow(timeline.date)
            let y = frame.line(now)
            ZStack(alignment: .topLeading) {
                ForEach(0..<DayFrame.rows, id: \.self) { index in
                    let line = frame.line(Double(index))
                    if abs(line - y) > 14 {
                        Text(hourLabel(index))
                            .font(.allo(10, weight: 500))
                            .foregroundStyle(Color.muted.opacity(0.7))
                            .gutter(line)
                    }
                }
                if now >= 0, now <= Double(DayFrame.rows) {
                    Rectangle()
                        .fill(Color.nowLine)
                        .frame(width: frame.eventWidth, height: 1.5)
                        .position(x: frame.eventX + frame.eventWidth / 2, y: y)
                    Circle()
                        .fill(Color.nowLine)
                        .frame(width: 7, height: 7)
                        .position(x: frame.eventX, y: y)
                    Text(clockLabel(timeline.date))
                        .font(.allo(10, weight: 600))
                        .foregroundStyle(Color.nowLine)
                        .gutter(y)
                }
            }
            .frame(width: frame.cal.width, height: frame.cal.height, alignment: .topLeading)
        }
    }
}

private func clockLabel(_ date: Date) -> String {
    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
    return "\(twelve(parts.hour ?? 0)):" + String(format: "%02d", parts.minute ?? 0)
}

private struct WeekHeader: View {
    let column: CGFloat
    private let calendar = Calendar.current
    private static let today = Date.now
    private static let week = (0..<7).map {
        Calendar.current.date(byAdding: .day, value: $0, to: Calendar.current.dateInterval(of: .weekOfYear, for: today)?.start ?? today) ?? today
    }

    var body: some View {
        let today = Self.today
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(today.formatted(.dateTime.month(.abbreviated)))
                    .font(.allo(17, weight: 700))
                    .foregroundStyle(Color.cardInk)
                Text(today.formatted(.dateTime.year()))
                    .font(.allo(10.5, weight: 500))
                    .foregroundStyle(Color.muted)
            }
            .fixedSize()
            .frame(width: column, alignment: .leading)
            ForEach(Self.week, id: \.self) { day in
                let isToday = calendar.isDate(day, inSameDayAs: today)
                VStack(spacing: 1) {
                    Text(calendar.veryShortStandaloneWeekdaySymbols[calendar.component(.weekday, from: day) - 1])
                        .font(.allo(10, weight: 500))
                        .foregroundStyle(Color.muted.opacity(0.8))
                    Text("\(calendar.component(.day, from: day))")
                        .font(.allo(14, weight: isToday ? 700 : 500))
                        .monospacedDigit()
                        .foregroundStyle(isToday ? Color.white : Color.cardInk.opacity(calendar.isDateInWeekend(day) ? 0.45 : 0.85))
                        .frame(width: 23, height: 23)
                        .background(isToday ? Color.violet : .clear, in: .circle)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .hotReload()
    }
}

private extension View {
    func slot(_ row: Int, _ duration: String, in frame: DayFrame) -> some View {
        let rect = frame.rect(row, duration)
        return self.frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
    }

    func gutter(_ y: CGFloat) -> some View {
        fixedSize().frame(width: DayFrame.labelWidth, alignment: .leading).position(x: DayFrame.inset + DayFrame.labelWidth / 2, y: y)
    }
}
