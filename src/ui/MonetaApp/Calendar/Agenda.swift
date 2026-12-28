import Moneta
import SwiftUI

enum AgendaLook: Int {
    case tiles, rows

    @MainActor static let design = Design("Agenda", count: 2)
    @MainActor static var current: AgendaLook { AgendaLook(rawValue: design.pick) ?? .tiles }
}

struct Agenda: View {
    private static let step = 90
    private static let furthest = 730

    private struct Plan {
        var range: ClosedRange<Int>
        var days: [Date] = []
        var events: [Date: [CalendarEvent]] = [:]
    }

    let selected: Date
    @Binding var shown: Date
    @State private var plan: Plan?
    @State private var top: Date?
    @State private var reported: Date?

    var body: some View {
        ZStack {
            if let plan { list(plan) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { go(to: selected) }
        .onChange(of: eventStore.drawn.version) { if let plan { widen(plan.range) } }
        .onChange(of: top) { _, day in report(day) }
        .onChange(of: shown) { _, day in if day != reported { go(to: day) } }
        .offers(AgendaLook.design)
        .hotReload()
    }

    private func list(_ plan: Plan) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if plan.range.lowerBound > -Self.furthest { more("Show earlier") { widen(plan.range.lowerBound - Self.step...plan.range.upperBound) } }
                ForEach(plan.days, id: \.self) { day in
                    AgendaDay(day: day, planned: plan.events[day] ?? [], opensMonth: opensMonth(day, in: plan.days))
                }
                if plan.range.upperBound < Self.furthest { more("Show later") { widen(plan.range.lowerBound...plan.range.upperBound + Self.step) } }
            }
            .scrollTargetLayout()
            .padding(.bottom, TabBar.clearance)
        }
        .scrollPosition(id: $top, anchor: .top)
    }

    private func more(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.allo(13, weight: 600))
            .foregroundStyle(Color.violetInk)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
            .buttonStyle(PressStyle())
    }

    private func opensMonth(_ day: Date, in days: [Date]) -> Bool {
        guard let index = days.firstIndex(of: day), index > 0 else { return false }
        return !Calendar.current.isDate(days[index - 1], equalTo: day, toGranularity: .month)
    }

    private func go(to moment: Date) {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: moment)
        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: day).day!
        let range = plan?.range ?? -Self.step...Self.step
        widen(min(range.lowerBound, offset - 7)...max(range.upperBound, offset + Self.step))
        withAnimation(top == nil ? nil : .smooth(duration: 0.3)) { top = plan?.days.first { $0 >= day } }
    }

    private func widen(_ range: ClosedRange<Int>) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        var next = Plan(range: range)
        for offset in range {
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            let events = eventStore.events(on: day)
            guard offset == 0 || !events.isEmpty else { continue }
            next.days.append(day)
            next.events[day] = events
        }
        plan = next
        eventStore.look(at: DateInterval(start: calendar.date(byAdding: .day, value: range.lowerBound, to: today)!, end: calendar.date(byAdding: .day, value: range.upperBound, to: today)!))
    }

    private func report(_ day: Date?) {
        guard let day, !Calendar.current.isDate(day, equalTo: shown, toGranularity: .month) else { return }
        reported = day
        shown = day
    }
}

private struct AgendaDay: View {
    static let side: CGFloat = 16
    static let gutter: CGFloat = 48
    private static let mark: CGFloat = 32

    let day: Date
    let planned: [CalendarEvent]
    let opensMonth: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if opensMonth {
                Text(day.formatted(.dateTime.month(.wide).year()))
                    .font(.allo(17, weight: 700))
                    .foregroundStyle(Color.cardInk)
                    .padding(.top, 20)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            agenda
        }
        .padding(.horizontal, Self.side)
        .hotReload()
    }

    private var agenda: some View {
        let events = planned.sorted { ($0.inAllDayRow ? 0 : 1, $0.start, $0.title, $0.id) < ($1.inAllDayRow ? 0 : 1, $1.start, $1.title, $1.id) }
        return TimelineView(.everyMinute) { clock in
            let today = Calendar.current.isDate(day, inSameDayAs: clock.date)
            let next = today ? events.first { !$0.inAllDayRow && $0.start > clock.date } : nil
            switch AgendaLook.current {
            case .tiles:
                HStack(alignment: .top, spacing: 0) {
                    date(today)
                    VStack(alignment: .leading, spacing: 4) { list(events, next: next, today: today) }
                }
                .padding(.vertical, 6)
            case .rows:
                VStack(alignment: .leading, spacing: 0) {
                    heading(today)
                    list(events, next: next, today: today)
                }
                .padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder private func list(_ events: [CalendarEvent], next: CalendarEvent?, today: Bool) -> some View {
        if events.isEmpty {
            Text("Nothing planned")
                .font(.row)
                .foregroundStyle(Color.muted)
                .frame(minHeight: 44)
        }
        ForEach(events, id: \.self) { event in
            if event == next { AgendaNow() }
            Button { eventStore.open(event) } label: {
                switch AgendaLook.current {
                case .tiles: AgendaTile(event: event)
                case .rows: AgendaRow(event: event)
                }
            }
            .buttonStyle(PressStyle())
            .fadesWhenOver(event)
            .speaks(event)
        }
        if today, next == nil, events.contains(where: { !$0.inAllDayRow }) { AgendaNow() }
    }

    private func date(_ today: Bool) -> some View {
        VStack(spacing: 2) {
            Text(day.formatted(.dateTime.weekday(.abbreviated)))
                .font(.allo(11, weight: 600))
                .foregroundStyle(today ? Color.violetInk : Color.muted)
            Text(day.formatted(.dateTime.day()))
                .font(.allo(17, weight: today ? 700 : 600, digits: true))
                .foregroundStyle(today ? Color.white : Color.cardInk)
                .frame(width: Self.mark, height: Self.mark)
                .background(today ? Color.violet : .clear, in: .circle)
        }
        .frame(width: Self.mark)
        .frame(width: Self.gutter, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((today ? "Today, " : "") + day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityAddTraits(.isHeader)
    }

    private func heading(_ today: Bool) -> some View {
        HStack(spacing: 6) {
            Text(today ? "Today" : day.formatted(.dateTime.weekday(.wide))).foregroundStyle(today ? Color.violetInk : Color.cardInk)
            Text(day.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(Color.muted)
        }
        .font(.text(15, weight: 700))
        .padding(.top, 12)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct AgendaTile: View {
    let event: CalendarEvent

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Capsule().fill(event.tone.faint).frame(width: Tone.barWidth)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.label).font(.text(15, weight: 600)).strikethrough(event.declined).lineLimit(2)
                if !event.allDay { AgendaDetail(event: event, time: event.when).foregroundStyle(event.tone.ink.opacity(0.75)) }
            }
            .multilineTextAlignment(.leading)
        }
        .foregroundStyle(event.tone.ink)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { event.tone.surface(RoundedRectangle(cornerRadius: 10, style: .continuous), event.answer) }
        .opacity(event.declined ? 0.5 : 1)
        .contentShape(.rect)
        .hotReload()
    }
}

private struct AgendaRow: View {
    private static let clock: CGFloat = 64

    let event: CalendarEvent

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .trailing, spacing: 1) {
                if event.inAllDayRow {
                    Text("All day").foregroundStyle(Color.muted)
                } else {
                    Text(EventForm.clock(event.start)).foregroundStyle(Color.cardInk)
                    Text(EventForm.clock(event.end)).foregroundStyle(Color.muted)
                }
            }
            .font(.text(12.5, weight: 600, digits: true))
            .lineLimit(1)
            .frame(width: Self.clock * textSize.scale, alignment: .trailing)
            Capsule()
                .fill(event.answer == .needsAction ? .clear : event.tone.faint)
                .strokeBorder(event.tone.faint, lineWidth: 1)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.label).font(.text(15, weight: 600)).foregroundStyle(Color.cardInk).strikethrough(event.declined).lineLimit(2)
                AgendaDetail(event: event, time: event.inAllDayRow && !event.allDay ? event.when : nil).foregroundStyle(Color.muted)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 7)
        .frame(minHeight: 44)
        .opacity(event.declined ? 0.5 : 1)
        .contentShape(.rect)
        .hotReload()
    }
}

private struct AgendaDetail: View {
    let event: CalendarEvent
    let time: String?

    var body: some View {
        let place = eventStore.event(event)?.location.flatMap { $0.isEmpty || $0.hasPrefix("http") ? nil : EventForm.Place($0).name }
        let parts = [time, place].compactMap(\.self)
        if !parts.isEmpty {
            Text(parts.joined(separator: " \u{00B7} ")).font(.text(12.5, weight: 500, digits: true)).lineLimit(1).hotReload()
        }
    }
}

private struct AgendaNow: View {
    var body: some View {
        HStack(spacing: 0) {
            Circle().fill(Color.nowLine).frame(width: 8, height: 8)
            Rectangle().fill(Color.nowLine).frame(height: 2)
        }
        .frame(height: 10)
        .accessibilityHidden(true)
        .hotReload()
    }
}
