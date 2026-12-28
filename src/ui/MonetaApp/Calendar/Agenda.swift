import Moneta
import SwiftUI

enum AgendaLook: Int {
    case tiles, rows

    @MainActor static let design = Design("Agenda", count: 2)
    @MainActor static var current: AgendaLook { AgendaLook(rawValue: design.pick) ?? .tiles }
}

struct Agenda: View {
    let selected: Date
    @Binding var shown: Date
    @State private var pages: ClosedRange<Int>
    @State private var reported: Date?

    init(selected: Date, shown: Binding<Date>) {
        self.selected = selected
        _shown = shown
        _pages = State(initialValue: window(around: page(containing: selected, step: 7)))
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(pages, id: \.self) { page in AgendaWeek(page: page) }
                }
                .scrollTargetLayout()
                .padding(.bottom, TabBar.clearance)
            }
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.01, look)
            .onAppear { go(to: selected, reader) }
            .onChange(of: shown) { _, day in if day != reported { go(to: day, reader) } }
        }
        .offers(AgendaLook.design)
        .hotReload()
    }

    private func look(at weeks: [Int]) {
        guard let first = weeks.min(), let last = weeks.max() else { return }
        eventStore.look(at: DateInterval(start: start(of: first, step: 7), end: start(of: last + 1, step: 7)))
        let dates = days(of: first, step: 7)
        let day = dates.first(where: Calendar.current.isDateInToday) ?? dates[0]
        guard !Calendar.current.isDate(day, equalTo: shown, toGranularity: .month) else { return }
        reported = day
        shown = day
    }

    private func go(to day: Date, _ reader: ScrollViewProxy) {
        let week = page(containing: day, step: 7)
        pages = window(around: week)
        reader.scrollTo(week, anchor: .top)
        let dates = days(of: week, step: 7)
        let target = dates.first { $0 >= Calendar.current.startOfDay(for: day) && AgendaWeek.lists($0) }
        guard let target, target != dates[0] else { return }
        Task { reader.scrollTo(target, anchor: .top) }
    }
}

private struct AgendaWeek: View {
    static func lists(_ day: Date) -> Bool {
        Calendar.current.isDateInToday(day) || !eventStore.events(on: day).isEmpty
    }

    let page: Int

    var body: some View {
        let dates = days(of: page, step: 7)
        let planned = dates.map(eventStore.events)
        let today = dates.contains(where: Calendar.current.isDateInToday)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(dates.indices, id: \.self) { index in
                let day = dates[index]
                if isFirstOfMonth(day) { month(day) }
                if !planned[index].isEmpty || Calendar.current.isDateInToday(day) { AgendaDay(day: day, planned: planned[index]).id(day) }
            }
            if !today, planned.allSatisfy(\.isEmpty) { quiet(dates) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hotReload()
    }

    private func month(_ day: Date) -> some View {
        Text(day.formatted(.dateTime.month(.wide).year()))
            .font(.allo(17, weight: 700))
            .foregroundStyle(Color.cardInk)
            .padding(.horizontal, AgendaDay.side)
            .padding(.top, 20)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func quiet(_ dates: [Date]) -> some View {
        Text(dates[0].formatted(.dateTime.month(.abbreviated).day()) + " \u{2013} " + dates[6].formatted(.dateTime.month(.abbreviated).day()))
            .font(.allo(12, weight: 600, digits: true))
            .foregroundStyle(Color.hint)
            .padding(.leading, AgendaDay.side + AgendaDay.gutter)
            .frame(height: 36)
            .accessibilityValue("Nothing planned")
    }
}

private struct AgendaDay: View {
    static let side: CGFloat = 16
    static let gutter: CGFloat = 48
    private static let mark: CGFloat = 32

    let day: Date
    let planned: [CalendarEvent]

    var body: some View {
        let events = planned.sorted { ($0.inAllDayRow ? 0 : 1, $0.start, $0.title, $0.id) < ($1.inAllDayRow ? 0 : 1, $1.start, $1.title, $1.id) }
        TimelineView(.everyMinute) { clock in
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
        .padding(.horizontal, Self.side)
        .hotReload()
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
                .foregroundStyle(today ? Color.violet : Color.muted)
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
            Text(today ? "Today" : day.formatted(.dateTime.weekday(.wide))).foregroundStyle(today ? Color.violet : Color.cardInk)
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
