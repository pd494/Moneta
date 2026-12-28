import Moneta
import SwiftUI
import os

@MainActor let eventStore = EventStore()

@MainActor @Observable final class EventStore {
    private static let shownKey = "shownCalendars"
    private static let homeKey = "defaultCalendar"
    private static let weekStartKey = "weekStart"
    private static let log = Logger(subsystem: "app.moneta.ios", category: "events")

    struct Drawn: Sendable {
        var occurrences = Occurrences([], zone: .current)
        var rows: [CalendarEvent] = []
        var blocks: [String: Date] = [:]
        var zone = TimeZone.current
        var version = 0
    }

    struct Opened: Identifiable {
        var event: Event
        let times: Sketch
        var new = false
        var reveals = false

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

    enum Action {
        case edit(EventEdit), delete, respond(Event.Response)
    }

    struct Question {
        let event: Event
        let action: Action
        let done: (Int?) -> Void

        let scopes: [Scope]
    }

    private(set) var loaded = LoadedCalendars()
    @ObservationIgnored private var synced = LoadedCalendars()
    private(set) var shown = UserDefaults.standard.dictionary(forKey: shownKey) as? [String: Bool] ?? [:]
    private(set) var weekStart = WeekStart(rawValue: UserDefaults.standard.integer(forKey: weekStartKey)) ?? .monday
    private var chosenHome = UserDefaults.standard.string(forKey: homeKey)
    private(set) var drawn = Drawn() { didSet { weeks = [:] } }
    var opened: Opened?
    var asking: Question?
    var failure: String?
    var mailing: (() -> Void)?
    var lifted: CalendarEvent?
    var sketch: Sketch?
    var sketchFrame: CGRect?
    private var version = 0
    private let updates = CalendarRefresh()
    private var loading: Task<Void, Never>?
    @ObservationIgnored private var filling: Task<Void, Never>?
    @ObservationIgnored private var refill = false
    private let writes = CalendarWrites()
    private let cache = EventCache(database)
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
        row.occurrence.flatMap { drawn.occurrences.event($0, id: row.id, calendar: row.calendar) }
    }

    func open(_ row: CalendarEvent) {
        guard let event = event(row) else { return }
        let times = Sketch(start: row.start, end: row.end, allDay: row.allDay, tone: row.tone, title: row.title)
        sketch = times
        opened = Opened(event: event, times: times)
    }

    var writable: [CalendarListEntry] { loaded.calendars.filter(\.writable) }

    func editable(_ event: Event) -> Bool {
        calendar(of: event)?.writable == true && event.canChange
    }

    func editable(_ row: CalendarEvent) -> Bool {
        event(row).map(editable) == true
    }

    static func label(_ calendar: CalendarListEntry) -> String {
        calendar.primary == true && accountStore.calendarAccounts.count < 2 ? "Personal" : calendar.name
    }

    func calendar(of event: Event) -> CalendarListEntry? {
        loaded.calendars.first { $0.id == event.calendar }
    }

    func isOutlook(_ calendar: String?) -> Bool {
        let account = loaded.calendars.first { $0.id == calendar }?.account
        return accountStore.accounts.contains { $0.id == account && $0.kind == .microsoft }
    }

    func rules(of event: Event) -> [String] {
        guard let series = event.recurringEventId else { return event.recurrence ?? [] }
        return loaded.events.first { $0.id == series && $0.calendar == event.calendar }?.recurrence ?? []
    }

    var home: CalendarListEntry? {
        writable.first { $0.id == chosenHome && isShown($0) } ?? writable.first { $0.primary == true && isShown($0) } ?? writable.first(where: isShown) ?? writable.first
    }

    func calendars(of account: Account) -> [CalendarListEntry] {
        loaded.calendars.filter { $0.account == account.id }
    }

    func setHome(_ calendar: CalendarListEntry) {
        chosenHome = calendar.id
        UserDefaults.standard.set(calendar.id, forKey: Self.homeKey)
        if !isShown(calendar) { toggle(calendar) }
    }

    func setWeekStart(_ day: WeekStart) {
        weekStart = day
        weeks = [:]
        UserDefaults.standard.set(day.rawValue, forKey: Self.weekStartKey)
    }

    var homeTone: Tone { Tone(hex: home?.backgroundColor) }

    func draft(at start: Date) -> Bool {
        sketch = Sketch(start: start, end: start + 3600, allDay: false, tone: homeTone)
        guard draft() else {
            sketch = nil
            return false
        }
        opened?.reveals = true
        return true
    }

    func draft() -> Bool {
        guard let sketch, let calendar = home else { return false }
        var edit = EventEdit()
        edit.id = Self.newID
        edit.title = ""
        edit.start = sketch.start
        edit.end = sketch.end
        edit.allDay = sketch.allDay
        edit.startZone = drawn.zone
        guard let change = try? loaded.creating(edit, in: calendar.id, zone: drawn.zone) else { return false }
        opened = Opened(event: change.added[0], times: sketch, new: true)
        return true
    }

    func create(_ draft: Event, _ edit: EventEdit) {
        var edit = edit
        edit.id = draft.id
        guard let calendar = edit.calendar ?? draft.calendar else { return }
        create(edit, in: calendar)
    }

    private func block(of todo: Todo) -> Event? {
        let blocks = loaded.events.filter { $0.todo == todo.id && rules(of: $0).isEmpty && editable($0) }
        return blocks.first { calendar(of: $0).map(isShown) == true } ?? blocks.first
    }

    func length(of todo: Todo) -> TimeInterval {
        guard let block = block(of: todo), !block.start.isDay else { return todo.blockLength }
        return block.end.instant(in: drawn.zone).timeIntervalSince(block.start.instant(in: drawn.zone))
    }

    func block(_ todo: Todo, at start: Date) {
        let end = start + length(of: todo)
        var edit = EventEdit()
        if let block = block(of: todo) {
            let old = (block.start.instant(in: drawn.zone), block.end.instant(in: drawn.zone), block.start.isDay)
            edit.setTimes(start: start, end: end, allDay: false, from: old, zone: drawn.zone)
            if let calendar = calendar(of: block), !isShown(calendar) { toggle(calendar) }
            return land(save(block, .edit(edit), scope: .this))
        }
        edit.start = start
        edit.end = end
        guard let calendar = home else {
            failure = "Couldn't schedule the to-do."
            return land(nil)
        }
        edit.id = Self.newID
        edit.allDay = false
        edit.startZone = drawn.zone
        edit.block(todo)
        create(edit, in: calendar.id)
    }

    private func land(_ landing: Int?) {
        if let landing { sketch?.landing = landing } else { sketch = nil }
    }

    private func create(_ edit: EventEdit, in calendar: String) {
        let events = moneta.events.on(loaded.calendars.first { $0.id == calendar }?.account)
        let landing = commit(failure: "Couldn't create the event.") { try $0.creating(edit, in: calendar, zone: $1) } call: { [edit] notify in
            _ = try await events.create(in: calendar, edit.notifying(notify))
        }
        land(landing)
    }

    func move(_ row: CalendarEvent, to start: Date, _ end: Date, done: @escaping (Int?) -> Void) {
        guard let event = event(row) else { return done(nil) }
        var edit = EventEdit()
        edit.setTimes(start: start, end: end, allDay: row.allDay, from: (row.start, row.end, row.allDay), zone: drawn.zone)
        change(event, edit, done: done)
    }

    func change(_ event: Event, _ edit: EventEdit, done: @escaping (Int?) -> Void = { _ in }) {
        var edit = edit
        edit.displayZone = drawn.zone
        perform(.edit(edit), on: event, scopes: loaded.scopes(for: event, edit: edit, zone: drawn.zone), done: done)
    }

    func delete(_ event: Event, done: @escaping (Int?) -> Void) {
        perform(.delete, on: event, scopes: loaded.scopes(for: event, edit: nil, zone: drawn.zone), done: done)
    }

    func canAnswer(_ event: Event) -> Bool {
        calendar(of: event)?.accessRole == .owner && event.invited
    }

    func respond(to event: Event, _ response: Event.Response) {
        if event.recurringEventId == nil, event.myAnswer == response { return }
        let scopes = loaded.scopes(for: event, edit: nil, zone: drawn.zone).filter { $0 != .following }
        perform(.respond(response), on: event, scopes: scopes) { _ in }
    }

    private func perform(_ action: Action, on event: Event, scopes: [Scope], done: @escaping (Int?) -> Void) {
        if event.recurringEventId == nil {
            done(save(event, action, scope: .this))
        } else {
            asking = Question(event: event, action: action, done: done, scopes: scopes)
        }
    }

    func answer(_ scope: Scope?) {
        guard let question = asking else { return }
        asking = nil
        question.done(scope.flatMap { save(question.event, question.action, scope: $0) })
    }

    private func save(_ event: Event, _ action: Action, scope: Scope) -> Int? {
        guard let calendar = event.calendar else { return nil }
        let events = moneta.events.on(event.account)
        switch action {
        case .edit(var edit):
            if scope == .following { edit.id = Self.newID }
            return commit(failure: "Couldn't save the change.") { try $0.editing(event, scope: scope, edit, zone: $1) } call: { [edit] notify in
                _ = try await events.edit(event.id, in: calendar, scope: scope, edit.notifying(notify))
            }
        case .delete:
            return commit(failure: "Couldn't delete the event.") { try $0.deleting(event, scope: scope, zone: $1) } call: { notify in
                do {
                    try await events.delete(event.id, in: calendar, scope: scope, notify: notify)
                } catch where Events.gone(error) {}
            }
        case .respond(let response):
            return commit(failure: "Couldn't send your answer.") { loaded, _ in try loaded.answering(event, scope: scope, response) } call: { _ in
                try await events.respond(to: event.id, in: calendar, scope: scope, response, notify: .all)
            }
        }
    }

    private func redrawLoaded() {
        var latest = synced
        for change in writes.changes { latest.apply(change) }
        loaded = latest
        if let event = opened?.event { opened?.event = loaded.latest(event) }
        version += 1
        draw()
    }

    private func commit(
        failure message: String,
        notify: Notify = .none,
        _ planned: @escaping (LoadedCalendars, TimeZone) throws -> LoadedCalendars.Change,
        call: @escaping @Sendable (Notify) async throws -> Void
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
        writes.enqueue(change, at: version + 1) {
            if Self.fixture == nil { try await call(notify) }
        } complete: { [self] error in
            if let error {
                Self.log.error("Saving a change failed: \(error.localizedDescription)")
                if Events.wouldMailGuests(error), mailing == nil {
                    mailing = { [self] in _ = commit(failure: message, notify: .all, planned, call: call) }
                } else {
                    failure = message
                }
                redrawLoaded()
            }
            refresh()
        }
        redrawLoaded()
        return version
    }

    func look(at interval: DateInterval) {
        if interval != visible, loading != nil, filling == nil, updates.needsRefresh() { refresh() }
        visible = interval
        drawn.occurrences.warm(around: interval)
    }

    func load() async {
        let task = Task {
            if let fixture = Self.fixture {
                synced = fixture
                return redrawLoaded()
            }
            if synced.calendars.isEmpty { await readCache() }
            guard !Task.isCancelled else { return }
            do {
                try await updates.watch(moneta.events) { self.refresh() }
            } catch where Task.isCancelled {
            } catch {
                Self.log.error("Calendar updates stopped: \(error.localizedDescription)")
            }
        }
        loading = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    func accountsChanged() {
        refresh()
        guard Self.fixture == nil else { return }
        Task {
            do {
                try await moneta.events.watchCalendars()
            } catch {
                Self.log.error("Watching the calendars failed: \(error.localizedDescription)")
            }
        }
    }

    private func readCache() async {
        try? FileManager.default.removeItem(at: .cachesDirectory.appending(path: "events.json"))
        do {
            let cached = try await cache.read()
            guard !Task.isCancelled else { return }
            synced = cached
            redrawLoaded()
        } catch {
            Self.log.error("Reading the saved events failed: \(error.localizedDescription)")
            clearCache()
        }
    }

    private func clearCache() {
        do {
            try cache.clear()
        } catch {
            Self.log.error("Clearing the saved events failed: \(error.localizedDescription)")
        }
    }

    private func refresh() {
        refill = true
        guard filling == nil, Self.fixture == nil else { return }
        let started = session
        filling = Task {
            while refill, session == started {
                refill = false
                let sent = writes.sent
                do {
                    for try await arrival in moneta.events.everyCalendar(cachedIn: cache) {
                        guard session == started else { return }
                        let changed = synced.add(arrival)
                        let confirmed = writes.confirm(sent, by: arrival)
                        if changed || confirmed { redrawLoaded() }
                    }
                } catch {
                    Self.log.error("Loading events failed: \(error.localizedDescription)")
                }
            }
            if session == started { filling = nil }
        }
    }

    func zoneChanged() {
        NSTimeZone.resetSystemTimeZone()
        draw()
    }

    func clear() {
        session += 1
        mailing = nil
        loading?.cancel()
        loading = nil
        filling?.cancel()
        filling = nil
        refill = false
        writes.cancelAll()
        synced = LoadedCalendars()
        loaded = synced
        shown = [:]
        UserDefaults.standard.removeObject(forKey: Self.shownKey)
        chosenHome = nil
        UserDefaults.standard.removeObject(forKey: Self.homeKey)
        drawing?.cancel()
        drawing = nil
        redraw = false
        drawn = Drawn()
        opened = nil
        asking = nil
        lifted = nil
        sketch = nil
        clearCache()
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
        let items = loaded.events(shownIn: shown)
        try Task.checkCancellation()
        let occurrences = Occurrences(items, zone: zone)
        try Task.checkCancellation()
        _ = occurrences.occurrences(in: visible)
        try Task.checkCancellation()
        let blocks = Dictionary(items.compactMap { item in item.todo.map { ($0, item.start.instant(in: zone)) } }) { $1 }
        return Drawn(occurrences: occurrences, rows: items.map { CalendarEvent($0, in: zone) }, blocks: blocks, zone: zone)
    }

    private static var newID: String { UUID().uuidString.lowercased().replacing("-", with: "") }
}
