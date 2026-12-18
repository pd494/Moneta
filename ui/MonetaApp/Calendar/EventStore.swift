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
        var version = 0
    }

    struct Opened: Identifiable {
        let event: Event
        var new = false

        var id: String { event.id }
    }

    struct Sketch: Equatable {
        var start: Date
        var end: Date
        var allDay: Bool
        var tone: Tone
        var title = ""
        var landing: Int?
    }

    struct Question {
        let event: Event
        let edit: EventEdit?
        let done: (Int?) -> Void

        var allowsThisEvent: Bool { edit.map { $0.calendar == nil && !$0.repeats } ?? true }
    }

    private(set) var loaded = LoadedCalendars()
    private(set) var shown = UserDefaults.standard.dictionary(forKey: shownKey) as? [String: Bool] ?? [:]
    private(set) var drawn = Drawn() { didSet { weeks = [:] } }
    var opened: Opened?
    var asking: Question?
    var failure: String?
    var lifted: CalendarEvent?
    var sketch: Sketch?
    var sketchFrame: CGRect?
    var cardTop: CGFloat?
    private var version = 0
    private var loading: Task<Void, Never>?
    @ObservationIgnored private var filling: Task<Void, Never>?
    @ObservationIgnored private var refill = false
    @ObservationIgnored private var pending: [Int: (key: String, change: LoadedCalendars.Change)] = [:]
    @ObservationIgnored private var writes: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var drawing: Task<Void, Never>?
    @ObservationIgnored private var weeks: [Int: (dates: [Date], timed: [[CalendarEvent]], bars: [AllDayRow.Bar])] = [:]
    @ObservationIgnored private var redraw = false
    @ObservationIgnored private var visible = DateInterval(start: .now, end: Calendar.current.date(byAdding: .weekOfYear, value: 1, to: .now)!)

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
        guard let event = event(row) else { return }
        sketch = Sketch(start: row.start, end: row.end, allDay: row.allDay, tone: row.tone, title: row.title)
        opened = Opened(event: event)
    }

    var writable: [CalendarListEntry] { loaded.calendars.filter(\.writable) }

    func editable(_ event: Event) -> Bool {
        calendar(of: event)?.writable == true && event.canChange
    }

    func editable(_ row: CalendarEvent) -> Bool {
        event(row).map(editable) == true
    }

    static func label(_ calendar: CalendarListEntry) -> String {
        calendar.primary == true ? "Personal" : calendar.name
    }

    func calendar(of event: Event) -> CalendarListEntry? {
        loaded.calendars.first { $0.id == event.calendar }
    }

    func rules(of event: Event) -> [String] {
        guard let series = event.recurringEventId else { return event.recurrence ?? [] }
        return loaded.events.first { $0.id == series && $0.calendar == event.calendar }?.recurrence ?? []
    }

    var home: CalendarListEntry? {
        writable.first { $0.primary == true && isShown($0) } ?? writable.first(where: isShown) ?? writable.first
    }

    var homeTone: Tone { Tone(hex: home?.backgroundColor) }

    @discardableResult func draft() -> Bool {
        guard let sketch, let calendar = home else { return false }
        var edit = EventEdit()
        edit.id = Self.newID
        edit.title = ""
        edit.start = sketch.start
        edit.end = sketch.end
        edit.allDay = sketch.allDay
        edit.startZone = drawn.zone
        guard let change = try? loaded.creating(edit, in: calendar.id, zone: drawn.zone) else { return false }
        opened = Opened(event: change.added[0], new: true)
        return true
    }

    func create(_ draft: Event, _ edit: EventEdit) {
        var edit = edit
        edit.id = draft.id
        guard let calendar = edit.calendar ?? draft.calendar else { return }
        let landing = commit(failure: "Couldn't create the event.") { try $0.creating(edit, in: calendar, zone: $1) } call: { [edit] in
            _ = try await moneta.events.create(in: calendar, edit)
        }
        if let landing { sketch?.landing = landing } else { sketch = nil }
    }

    func move(_ row: CalendarEvent, to start: Date, _ end: Date, done: @escaping (Int?) -> Void) {
        guard let event = event(row) else { return done(nil) }
        var edit = EventEdit()
        edit.start = start
        edit.end = end
        if row.allDay {
            edit.allDay = true
            edit.startZone = .current
        }
        change(event, edit, done: done)
    }

    func change(_ event: Event, _ edit: EventEdit?, done: @escaping (Int?) -> Void = { _ in }) {
        guard event.recurringEventId == nil else {
            asking = Question(event: event, edit: edit, done: done)
            return
        }
        done(save(event, edit, scope: .this))
    }

    func answer(_ scope: Scope?) {
        guard let question = asking else { return }
        asking = nil
        question.done(scope.flatMap { save(question.event, question.edit, scope: $0) })
    }

    private func save(_ event: Event, _ edit: EventEdit?, scope: Scope) -> Int? {
        guard let calendar = event.calendar else { return nil }
        guard var edit else {
            return commit(failure: "Couldn't delete the event.") { try $0.deleting(event, scope: scope, zone: $1) } call: {
                do {
                    try await moneta.events.delete(event.id, in: calendar, scope: scope)
                } catch where Events.gone(error) {}
            }
        }
        if scope == .following { edit.id = Self.newID }
        return commit(failure: "Couldn't save the change.") { try $0.editing(event, scope: scope, edit, zone: $1) } call: { [edit] in
            _ = try await moneta.events.edit(event.id, in: calendar, scope: scope, edit)
        }
    }

    @discardableResult private func apply(_ change: LoadedCalendars.Change) -> Int {
        loaded.apply(change)
        version += 1
        draw()
        return version
    }

    @discardableResult private func commit(
        failure message: String,
        _ planned: (LoadedCalendars, TimeZone) throws -> LoadedCalendars.Change,
        call: @escaping @Sendable () async throws -> Void
    ) -> Int? {
        let change: LoadedCalendars.Change
        do {
            change = try planned(loaded, drawn.zone)
        } catch {
            Self.log.error("Planning a change failed: \(error.localizedDescription)")
            failure = message
            draw()
            return nil
        }
        let drawnAt = apply(change)
        let series = change.removed.contains { $0.recurrence != nil }
        let key = (change.removed + change.added).first.map { $0.recurringEventId ?? $0.id } ?? ""
        pending[drawnAt] = (key, change)
        let started = session
        let previous = writes[key]
        let write = Task {
            await previous?.value
            let failed: Error?
            do {
                try await call()
                failed = nil
            } catch {
                failed = error
            }
            guard session == started else { return }
            pending[drawnAt] = nil
            if let failed {
                Self.log.error("Saving a change failed: \(failed.localizedDescription)")
                failure = message
            }
            let queued = pending.contains { $0.key > drawnAt && $0.value.key == key }
            if failed != nil && !queued { apply(change.reversed) }
            if series || queued || filling != nil { refresh() }
            await persist()
        }
        writes[key] = write
        Task {
            await write.value
            if writes[key] == write { writes[key] = nil }
        }
        return drawnAt
    }

    private func persist() async {
        do {
            try await Self.encode(loaded).write(to: Self.file, options: .atomic)
        } catch {
            Self.log.error("Saving events failed: \(error.localizedDescription)")
        }
    }

    func look(at interval: DateInterval) {
        visible = interval
        drawn.occurrences.warm(around: interval)
    }

    func load() async {
        let task = Task {
            if let fixture = Self.fixture {
                loaded = fixture
                return draw()
            }
            if loaded.calendars.isEmpty, let cached = try? await Self.read() {
                guard !Task.isCancelled else { return }
                loaded = cached
                draw()
            }
            refresh()
            await filling?.value
        }
        loading = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func refresh() {
        refill = true
        guard filling == nil, Self.fixture == nil else { return }
        let started = session
        filling = Task {
            while refill, session == started {
                refill = false
                do {
                    for try await arrival in moneta.events.everyCalendar() {
                        guard session == started else { return }
                        loaded.add(arrival)
                        pending.keys.sorted().forEach { loaded.apply(pending[$0]!.change) }
                        version += 1
                        draw()
                    }
                    await persist()
                } catch {
                    Self.log.error("Loading events failed: \(error.localizedDescription)")
                }
            }
            filling = nil
        }
    }

    func zoneChanged() {
        NSTimeZone.resetSystemTimeZone()
        draw()
    }

    func clear() {
        session += 1
        loading?.cancel()
        loading = nil
        filling?.cancel()
        filling = nil
        refill = false
        pending = [:]
        writes.values.forEach { $0.cancel() }
        writes = [:]
        loaded = LoadedCalendars()
        shown = [:]
        UserDefaults.standard.removeObject(forKey: Self.shownKey)
        drawing?.cancel()
        drawing = nil
        redraw = false
        drawn = Drawn()
        opened = nil
        asking = nil
        lifted = nil
        sketch = nil
        try? FileManager.default.removeItem(at: Self.file)
    }

    private func draw() {
        redraw = true
        guard drawing == nil else { return }
        drawing = Task {
            while redraw {
                redraw = false
                let shown = Set(loaded.calendars.filter(isShown).map(\.id))
                let stamp = version
                guard var next = try? await Self.build(loaded, shown, .current, visible), !Task.isCancelled else { return }
                next.version = stamp
                drawn = next
                if let landing = sketch?.landing, stamp >= landing { sketch = nil }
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

    private static var newID: String { UUID().uuidString.lowercased().replacing("-", with: "") }

    @concurrent private static func read() async throws -> LoadedCalendars {
        try JSONDecoder().decode(LoadedCalendars.self, from: Data(contentsOf: file))
    }

    @concurrent private static func encode(_ loaded: LoadedCalendars) async throws -> Data {
        try JSONEncoder().encode(loaded)
    }
}
