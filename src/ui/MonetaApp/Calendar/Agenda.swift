import Moneta
import SwiftUI

struct Agenda: View {
    private static let step = 90
    private static let furthest = 730

    private struct Plan {
        var range: ClosedRange<Int>
        var days: [Date] = []
        var events: [Date: [CalendarEvent]] = [:]
        var monthStarts: Set<Date> = []
    }

    let selected: Date
    @Binding var shown: Date
    @State private var plan: Plan?
    @State private var position = ScrollPosition(idType: Date.self)
    @State private var reported: Date?

    var body: some View {
        ZStack {
            if let plan { list(plan) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { go(to: selected) }
        .onChange(of: ObjectIdentifier(eventStore.drawn.occurrences)) { if let plan { widen(plan.range) } }
        .onChange(of: healthStore.days) { if let plan { widen(plan.range) } }
        .onChange(of: top) { _, day in report(day) }
        .onChange(of: shown) { _, day in if day != reported { go(to: day) } }
        .hotReload()
    }

    private var top: Date? { position.viewID(type: Date.self) }

    private func list(_ plan: Plan) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if plan.range.lowerBound > -Self.furthest { more("Show earlier") { widen(plan.range.lowerBound - Self.step...plan.range.upperBound) } }
                ForEach(plan.days, id: \.self) { day in
                    AgendaDay(day: day, events: plan.events[day] ?? [], opensMonth: plan.monthStarts.contains(day))
                }
                if plan.range.upperBound < Self.furthest { more("Show later") { widen(plan.range.lowerBound...plan.range.upperBound + Self.step) } }
            }
            .scrollTargetLayout()
            .padding(.bottom, TabBar.clearance)
        }
        .scrollPosition($position, anchor: .top)
    }

    private func more(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.text(13, weight: 600))
            .foregroundStyle(Color.violetInk)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
            .buttonStyle(PressStyle())
    }

    private func go(to moment: Date) {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: moment)
        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: day).day!
        guard let range = plan?.range else { return widen(offset...offset + Self.step) }
        let wanted = min(range.lowerBound, offset)...max(range.upperBound, offset + Self.step)
        let widened = wanted != range
        if widened { widen(wanted) }
        guard let next = plan?.days.first(where: { $0 >= day }) else { return }
        guard !widened else { return hold(next) }
        withAnimation(.settle) { position.scrollTo(id: next, anchor: .top) }
    }

    private func hold(_ day: Date) {
        Task { position.scrollTo(id: day, anchor: .top) }
    }

    private func widen(_ range: ClosedRange<Int>) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        var next = Plan(range: range)
        for offset in range {
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            let events = eventStore.listed(on: day)
            guard offset == 0 || !events.isEmpty else { continue }
            if let last = next.days.last, !calendar.isDate(last, equalTo: day, toGranularity: .month) { next.monthStarts.insert(day) }
            next.days.append(day)
            next.events[day] = events
        }
        let moved = top.flatMap { held in plan?.days.firstIndex(of: held) == next.days.firstIndex(of: held) ? nil : held }
        plan = next
        if let moved { hold(moved) }
        eventStore.look(at: DateInterval(start: calendar.date(byAdding: .day, value: range.lowerBound, to: today)!, end: calendar.date(byAdding: .day, value: range.upperBound, to: today)!))
    }

    private func report(_ day: Date?) {
        guard let day, !Calendar.current.isDate(day, equalTo: shown, toGranularity: .month) else { return }
        reported = day
        shown = day
    }
}

private struct AgendaDay: View {
    private static let side: CGFloat = 16

    let day: Date
    let events: [CalendarEvent]
    let opensMonth: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if opensMonth {
                Text(day.formatted(.dateTime.month(.wide).year()))
                    .font(.text(17, weight: 700))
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
        TimelineView(.everyMinute) { clock in
            let today = Calendar.current.isDate(day, inSameDayAs: clock.date)
            let next = today ? events.first { !$0.inAllDayRow && $0.start > clock.date } : nil
            VStack(alignment: .leading, spacing: 0) {
                heading(today)
                list(events, next: next, today: today)
            }
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder private func list(_ events: [CalendarEvent], next: CalendarEvent?, today: Bool) -> some View {
        if events.isEmpty {
            Text("Nothing planned")
                .font(.row)
                .foregroundStyle(Color.muted)
                .frame(minHeight: 44)
        }
        ForEach(events, id: \.key) { event in
            if event == next { AgendaNow() }
            Button { eventStore.open(event) } label: { AgendaRow(event: event) }
            .buttonStyle(PressStyle())
            .fadesWhenOver(event)
            .speaks(event)
        }
        if today, next == nil, events.contains(where: { !$0.inAllDayRow }) { AgendaNow() }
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

private struct AgendaRow: View {
    private static let clock: CGFloat = 64

    let event: CalendarEvent

    var body: some View {
        let done = event.done
        HStack(spacing: 10) {
            VStack(alignment: .trailing, spacing: 1) {
                if event.inAllDayRow {
                    Text("All day").foregroundStyle(Color.muted)
                } else {
                    Text(EventForm.clock(event.start)).foregroundStyle(Color.cardInk)
                    Text(EventForm.clock(event.end)).foregroundStyle(Color.muted)
                }
            }
            .font(.text(13, weight: 600, digits: true))
            .lineLimit(1)
            .frame(width: Self.clock * textSize.scale, alignment: .trailing)
            Capsule()
                .fill(event.answer == .needsAction ? .clear : event.tone.faint)
                .strokeBorder(event.tone.faint, lineWidth: 1)
                .frame(width: 4)
            if event.todo != nil { Checkbox(done: done, ink: event.tone.faint, mark: event.tone.onFaint) { todoStore.check(event) } }
            VStack(alignment: .leading, spacing: 2) {
                Text(event.label).font(.text(15, weight: 600)).foregroundStyle(Color.cardInk).strikethrough(event.declined || done).lineLimit(2)
                AgendaDetail(event: event, time: event.inAllDayRow && !event.allDay ? event.when : nil).foregroundStyle(Color.muted)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 7)
        .frame(minHeight: 44)
        .opacity(event.declined || done ? 0.5 : 1)
        .contentShape(.rect)
        .hotReload()
    }
}

private struct AgendaDetail: View {
    let event: CalendarEvent
    let time: String?

    var body: some View {
        let parts = [time, eventStore.event(event)?.placeName, event.detail].compactMap(\.self)
        Group {
            if !parts.isEmpty { Text(parts.joined(separator: " \u{00B7} ")).font(.text(13, weight: 500, digits: true)).lineLimit(1) }
        }
        .hotReload()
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
