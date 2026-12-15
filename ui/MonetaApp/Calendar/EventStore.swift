import Moneta
import SwiftUI
import os

@MainActor let eventStore = EventStore()

@MainActor @Observable final class EventStore {
    private nonisolated static let file = URL.cachesDirectory.appending(path: "events.json")
    private static let shownKey = "shownCalendars"
    private static let log = Logger(subsystem: "app.moneta.ios", category: "events")

    struct Drawn: Sendable {
        var occurrences = Occurrences([], zone: .current)
        var rows: [CalendarEvent] = []
        var zone = TimeZone.current
    }

    private(set) var loaded = LoadedCalendars()
    private(set) var shown = UserDefaults.standard.dictionary(forKey: shownKey) as? [String: Bool] ?? [:]
    private(set) var drawn = Drawn() { didSet { weeks = [:] } }
    var opened: Event?
    private var loading: Task<Void, Never>?
    @ObservationIgnored private var drawing: Task<Void, Never>?
    @ObservationIgnored private var weeks: [Int: (dates: [Date], timed: [[CalendarEvent]], bars: [AllDayRow.Bar])] = [:]
    @ObservationIgnored private var redraw = false
    @ObservationIgnored private var visible = DateInterval(start: .now, duration: 604_800)

    func isShown(_ calendar: CalendarListEntry) -> Bool {
        shown[calendar.id] ?? calendar.selected ?? false
    }

    func toggle(_ calendar: CalendarListEntry) {
        shown[calendar.id] = !isShown(calendar)
        UserDefaults.standard.set(shown, forKey: Self.shownKey)
        draw()
    }

    #if DEBUG
    static let fixture = UserDefaults.standard.string(forKey: "calendarData").map(fixtureCalendars)
    #else
    static let fixture: LoadedCalendars? = nil
    #endif

    func events(on day: Date) -> [CalendarEvent] {
        let drawn = drawn
        var calendar = Calendar.current
        calendar.timeZone = drawn.zone
        return drawn.occurrences.occurrences(in: calendar.dateInterval(of: .day, for: day)!).map { occurrence in
            var row = drawn.rows[occurrence.item]
            row.occurrence = occurrence
            row.start = occurrence.start
            row.end = max(occurrence.end, occurrence.start)
            if row.allDay, row.end == row.start { row.end = calendar.date(byAdding: .day, value: 1, to: row.start)! }
            return row
        }
    }

    func monthWeek(_ week: Int) -> (dates: [Date], timed: [[CalendarEvent]], bars: [AllDayRow.Bar]) {
        _ = drawn
        if let cached = weeks[week] { return cached }
        let dates = days(of: week, step: 7)
        let events = dates.map(self.events)
        let built = (dates, events.map { $0.filter { !$0.inAllDayRow } }, AllDayRow.bars(events.flatMap(\.self), across: dates))
        weeks[week] = built
        return built
    }

    func event(_ row: CalendarEvent) -> Event? {
        row.occurrence.map(drawn.occurrences.event)
    }

    func open(_ row: CalendarEvent) {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { opened = event(row) }
    }

    func look(at interval: DateInterval) {
        visible = interval
        drawn.occurrences.warm(around: interval)
    }

    func load() async {
        let task = Task { await fill() }
        loading = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func fill() async {
        if let fixture = Self.fixture {
            loaded = fixture
            draw()
            return
        }
        if loaded.calendars.isEmpty, let cached = try? await Self.read() {
            guard !Task.isCancelled else { return }
            loaded = cached
            draw()
        }
        do {
            for try await arrival in moneta.events.everyCalendar() {
                try Task.checkCancellation()
                loaded.add(arrival)
                draw()
            }
            let data = try await Self.encode(loaded)
            try Task.checkCancellation()
            try data.write(to: Self.file, options: .atomic)
        } catch {
            Self.log.error("Loading events failed: \(error.localizedDescription)")
        }
    }

    func zoneChanged() {
        NSTimeZone.resetSystemTimeZone()
        draw()
    }

    func clear() {
        loading?.cancel()
        loading = nil
        loaded = LoadedCalendars()
        shown = [:]
        UserDefaults.standard.removeObject(forKey: Self.shownKey)
        drawing?.cancel()
        drawing = nil
        redraw = false
        drawn = Drawn()
        opened = nil
        try? FileManager.default.removeItem(at: Self.file)
    }

    private func draw() {
        redraw = true
        guard drawing == nil else { return }
        drawing = Task {
            while redraw {
                redraw = false
                let shown = Set(loaded.calendars.filter(isShown).map(\.id))
                guard let next = try? await Self.build(loaded, shown, .current, visible), !Task.isCancelled else { return }
                drawn = next
                next.occurrences.warm(around: visible)
            }
            drawing = nil
        }
    }

    @concurrent private static func build(_ loaded: LoadedCalendars, _ shown: Set<String>, _ zone: TimeZone, _ visible: DateInterval) async throws -> Drawn {
        let items = loaded.events.filter { shown.contains($0.calendar ?? "") }
        try Task.checkCancellation()
        let occurrences = Occurrences(items, zone: zone)
        try Task.checkCancellation()
        _ = occurrences.occurrences(in: visible)
        try Task.checkCancellation()
        return Drawn(occurrences: occurrences, rows: items.map { CalendarEvent($0, in: zone) }, zone: zone)
    }

    @concurrent private static func read() async throws -> LoadedCalendars {
        try JSONDecoder().decode(LoadedCalendars.self, from: Data(contentsOf: file))
    }

    @concurrent private static func encode(_ loaded: LoadedCalendars) async throws -> Data {
        try JSONEncoder().encode(loaded)
    }
}
