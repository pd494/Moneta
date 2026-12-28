import SwiftUI

struct MiniDay: View {
    static let height: CGFloat = 92
    private static let hour: CGFloat = 72
    private static let days = 180
    private static let step: TimeInterval = 1800
    private static let block: CGFloat = 38

    let title: String
    let length: TimeInterval
    let placed: Date?
    var todo: String?
    let pick: (Date) -> Void
    @State private var day: Date
    @State private var preview: Date?
    @State private var strip: ScrollPosition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(title: String, length: TimeInterval, placed: Date?, todo: String? = nil, pick: @escaping (Date) -> Void) {
        (self.title, self.length, self.placed, self.todo, self.pick) = (title, length, placed, todo, pick)
        let day = Calendar.current.startOfDay(for: max(placed ?? .now, .now))
        _day = State(initialValue: day)
        _strip = State(initialValue: ScrollPosition(x: Self.opening(day, placed: placed)))
    }

    private var tone: Tone { eventStore.homeTone }
    private var shown: Date? { (preview ?? placed).flatMap { Calendar.current.isDate($0, inSameDayAs: day) ? $0 : nil } }

    var body: some View {
        VStack(spacing: 4) {
            dayLine
            ScrollView(.horizontal) { hours }
                .scrollPosition($strip)
        }
        .scrollIndicators(.hidden)
        .frame(height: Self.height, alignment: .top)
        .onChange(of: day) { _, day in
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { strip.scrollTo(x: Self.opening(day, placed: placed)) }
        }
        .sensoryFeedback(.selection, trigger: day)
        .sensoryFeedback(.selection, trigger: preview)
        .sensoryFeedback(.impact(weight: .medium), trigger: placed) { _, placed in placed != nil }
        .hotReload()
    }

    private var dayLine: some View {
        let today = Calendar.current.startOfDay(for: .now)
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(0..<Self.days, id: \.self) { offset in
                    dayButton(Calendar.current.date(byAdding: .day, value: offset, to: today)!)
                }
            }
            .padding(.horizontal, TodoList.side + TodoList.box)
        }
        .frame(height: 30)
    }

    private func dayButton(_ date: Date) -> some View {
        let chosen = date == day
        return Button { day = date } label: {
            Text(name(date))
                .font(.allo(13, weight: 600))
                .foregroundStyle(chosen ? Color.violet : .muted)
                .fixedSize()
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Color.violet.opacity(chosen ? 0.1 : 0), in: .capsule)
                .frame(height: 30)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func name(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.component(.day, from: date) == 1 { return date.formatted(.dateTime.month(.abbreviated).day()) }
        return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(Calendar.current.component(.day, from: date))"
    }

    private var hours: some View {
        let busy = eventStore.events(on: day).filter { !$0.inAllDayRow && !$0.declined && (todo == nil || eventStore.event($0)?.todo != todo) }
        return ZStack(alignment: .topLeading) {
            ForEach(0..<24, id: \.self, content: mark)
            ForEach(busy, id: \.self) { event in
                card(event.label, tone: event.tone.block, ink: event.tone.ink, from: event.start, to: event.end)
            }
            if let shown {
                card(title.isEmpty ? "New to-do" : title, detail: shown.formatted(.dateTime.hour().minute()), tone: tone.faint, ink: tone.onFaint, from: shown, to: shown + length)
                    .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: shown)
            }
        }
        .frame(width: 24 * Self.hour, height: 58, alignment: .topLeading)
        .contentShape(.rect)
        .onTapGesture { pick(slot(at: $0.x)) }
        .gesture(LongPress(changed: hold))
        .padding(.horizontal, TodoList.side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time")
        .accessibilityValue(shown?.formatted(.dateTime.hour().minute()) ?? "None")
        .accessibilityAdjustableAction { direction in
            let start = shown ?? slot(at: Self.offset(of: max(.now, day), in: day))
            pick(shown == nil ? start : start + (direction == .increment ? Self.step : -Self.step))
        }
    }

    private func mark(_ hour: Int) -> some View {
        let time = day + TimeInterval(hour) * 3600
        return VStack(alignment: .leading, spacing: 2) {
            Text(time.formatted(.dateTime.hour()))
                .font(.allo(11, weight: 600))
                .foregroundStyle(Color.hint)
                .fixedSize()
            Color.gridLine.frame(width: 1, height: Self.block + 4)
        }
        .frame(width: Self.hour, alignment: .leading)
        .offset(x: CGFloat(hour) * Self.hour)
    }

    private func card(_ title: String, detail: String? = nil, tone: Color, ink: Color, from start: Date, to end: Date) -> some View {
        let left = max(Self.offset(of: start, in: day), 0)
        let right = min(Self.offset(of: end, in: day), 24 * Self.hour)
        return VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.allo(12, weight: 600))
            if let detail { Text(detail).font(.allo(11, weight: 500)).opacity(0.8) }
        }
        .lineLimit(1)
        .foregroundStyle(ink)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(width: max(right - left - 2, 16), height: Self.block, alignment: .topLeading)
        .background(tone, in: .rect(cornerRadius: 8, style: .continuous))
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        .offset(x: left + 1, y: 18)
    }

    private func hold(_ state: UIGestureRecognizer.State, at point: CGPoint) {
        switch state {
        case .began, .changed:
            preview = slot(at: point.x)
        case .ended:
            if let preview { pick(preview) }
            preview = nil
        default:
            preview = nil
        }
    }

    private func slot(at x: CGFloat) -> Date {
        let seconds = min(max(x, 0), 24 * Self.hour - 1) / Self.hour * 3600
        return day + (seconds / Self.step).rounded(.down) * Self.step
    }

    private static func offset(of time: Date, in day: Date) -> CGFloat { time.timeIntervalSince(day) / 3600 * hour }

    private static func opening(_ day: Date, placed: Date?) -> CGFloat {
        let calendar = Calendar.current
        let start = placed.flatMap { calendar.isDate($0, inSameDayAs: day) ? $0 : nil }
            ?? (calendar.isDateInToday(day) ? .now : calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)!)
        let hours = (offset(of: start, in: day) / hour).rounded(.down)
        return min(max(hours * hour, 0), 19 * hour)
    }
}

struct TimeButton: View {
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(open ? Color.violet : .hint)
                .frame(width: 36, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .padding(.trailing, -8)
        .accessibilityLabel(open ? "Hide times" : "Pick a time")
    }
}
