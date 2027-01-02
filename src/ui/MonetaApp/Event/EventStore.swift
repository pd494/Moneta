import EventKit
import Moneta
import SwiftUI
import os

@MainActor let eventStore = EventStore()

@MainActor @Observable final class EventStore {
    private static let shownKey = "shownCalendars"
    private static let homeKey = "defaultCalendar"
    private static let weekStartKey = "weekStart"
    private static let undoTime = Duration.seconds(6)
    private static let scheduledAhead: TimeInterval = 14 * 86400
    private static let savedBefore: TimeInterval = 28 * 86400
    private static let savedAfter: TimeInterval = 84 * 86400
    private static let saveDelay = Duration.milliseconds(500)
    private static let log = Logger(subsystem: "app.moneta.ios", category: "events")

    struct Drawn: Sendable {
        var occurrences = Occurrences([], zone: .current)
        var rows: [CalendarEvent] = []
        var blocks: [String: Date] = [:]
        var zone = TimeZone.current
        var version = 0

        init() {}

        init(_ items: [Event], zone: TimeZone, isPast: (Event) -> Bool) {
            occurrences = Occurrences(items, zone: zone)
            rows = items.map { CalendarEvent($0, in: zone) }
            blocks = Dictionary(items.filter { !isPast($0) && !$0.inSeries }.compactMap { item in item.todo.map { ($0, item.start.instant(in: zone)) } }) { $1 }
            self.zone = zone
        }

        @MainActor static var saved: Drawn {
            guard EventStore.fixture == nil, moneta.backend.launchedSignedIn, let items: [Event] = firstFrame.read(.events) else { return Drawn() }
            return Drawn(items, zone: .current, isPast: \.done)
        }
    }

    struct Opened: Identifiable {
        var event: Event
        let times: Sketch
        var new = false
        var copied: Event?
        var typed: EventForm?
        var reveals = false

        var id: String { event.id }
    }

    struct Sketch: Equatable {
        var start: Date
        var end: Date
        var allDay: Bool
        var timed: DateInterval?
        var tone: Tone
        var title = ""
        var landing: Int?
    }

    enum Action {
        case edit(EventEdit), delete, respond(Event.Response, comment: String?)
    }

    struct Question {
        let event: Event
        let action: Action
        let done: (Int?) -> Void

        let scopes: [Scope]
    }

    struct Undoable: Hashable {
        let id: Int
        let text: String
        var discarded = false
    }

    struct GuestQuestion {
        let event: Event
        let action: Action
        let scope: Scope
        let done: (Int?) -> Void

        var deletes: Bool { if case .delete = action { true } else { false } }
    }

    private struct Place: Hashable {
        let account: String?
        let id: String

        init(_ calendar: CalendarListEntry) {
            account = calendar.account
            id = calendar.id
        }
    }

    private enum Sent: Equatable {
        case saved(UUID), refused
    }

    private(set) var loaded = LoadedCalendars()
    @ObservationIgnored private var synced = LoadedCalendars()
    private(set) var shown = UserDefaults.standard.dictionary(forKey: shownKey) as? [String: Bool] ?? [:]
    private(set) var weekStart = WeekStart(rawValue: UserDefaults.standard.integer(forKey: weekStartKey)) ?? .monday {
        didSet {
            weeks = [:]
            UserDefaults.standard.set(weekStart.rawValue, forKey: Self.weekStartKey)
        }
    }
    private var chosenHome = UserDefaults.standard.string(forKey: homeKey) {
        didSet { UserDefaults.standard.set(chosenHome, forKey: Self.homeKey) }
    }
    private(set) var drawn = Drawn.saved { didSet { weeks = [:] } }
    var opened: Opened?
    private(set) var ready: Opened?
    var asking: Question?
    var askingGuests: GuestQuestion?
    var failure: String?
    var mailing: EventWrite?
    @ObservationIgnored private(set) var refusals = 0
    var undoable: Undoable?
    @ObservationIgnored var undoing: (() -> Void)?
    @ObservationIgnored private var discards = 0
    @ObservationIgnored private var removals: [String: Int] = [:]
    var lifted: CalendarEvent?
    var sketch: Sketch?
    var sketchFrame: CGRect?
    @ObservationIgnored private var savedIDs: [String] = []
    private var version = 0
    private let updates = CalendarRefresh()
    private var loading: Task<Void, Never>?
    @ObservationIgnored private var filling: Task<Void, Never>?
    @ObservationIgnored private var refill = false
    @ObservationIgnored private lazy var writes = makeWrites()
    private let cache = EventCache(database)
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var drawing: Task<Void, Never>?
    @ObservationIgnored private var weeks: [Int: (dates: [Date], timed: [[CalendarEvent]], bars: [AllDayRow.Bar])] = [:]
    @ObservationIgnored private var redraw = false
    @ObservationIgnored private var hasRead = false
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var sentShown: [Place: Sent] = [:]
    @ObservationIgnored private var sendingShown: Task<Void, Never>?
    @ObservationIgnored private var visible = DateInterval(start: .now, end: Calendar.current.date(byAdding: .weekOfYear, value: 1, to: .now)!)

    func isShown(_ calendar: CalendarListEntry) -> Bool {
        shown[calendar.id] ?? calendar.selected ?? false
    }

    func toggle(_ calendar: CalendarListEntry) {
        shown[calendar.id] = !isShown(calendar)
        keepShown()
        sentShown = sentShown.filter { $0.key.id != calendar.id }
        draw()
        sendShown()
    }

    func renewWrites() {
        writes = makeWrites()
        writes.stop()
    }

    private func makeWrites() -> CalendarWrites {
        CalendarWrites(Self.fixture == nil ? database : LocalDatabase()) { [unowned self] write in
            if write.account == PhoneCalendars.account {
                guard try await !moneta.events.send(write, saving: phoneCalendars.save) else { return }
            } else {
                guard Self.fixture == nil, try await !moneta.events.on(write.account).send(write) else { return }
            }
            failure = "Couldn't add the Zoom link."
        } done: { [unowned self] write, error in
            if let error {
                refusals += 1
                Self.log.error("Saving a change failed: \(error.localizedDescription)")
                if Events.wouldMailGuests(error), mailing == nil { mailing = write.mailingGuests } else { failure = write.call.failure }
                redrawLoaded()
            }
            if write.account == PhoneCalendars.account { Task { await phoneCalendars.load() } } else { refresh() }
        }
    }

    var sentWrites: Set<Int> { writes.sent }

    func confirm(_ sent: Set<Int>, by phone: PhoneCalendars) -> Bool {
        phone.arrivals.reduce(false) { writes.confirm(sent, by: $1) || $0 }
    }

    private func keepShown() { UserDefaults.standard.set(shown, forKey: Self.shownKey) }

    private func sendShown() {
        guard Self.fixture == nil, sendingShown == nil else { return }
        let started = session
        sendingShown = Task {
            var sent = false
            while let calendar = loaded.calendars.first(where: { $0.account != PhoneCalendars.account && shown[$0.id] != nil && sentShown[Place($0)] == nil }), let value = shown[calendar.id] {
                do {
                    let saved = try await moneta.calendars.on(calendar.account).show(calendar.id, value)
                    guard session == started else { return }
                    if shown[calendar.id] != value { continue }
                    sentShown[Place(calendar)] = saved ? .saved(UUID()) : .refused
                    if saved { sent = true } else { Self.log.error("Google refused to show or hide a calendar") }
                } catch {
                    Self.log.info("Showing or hiding a calendar waits: \(error.localizedDescription)")
                    break
                }
            }
            guard session == started else { return }
            sendingShown = nil
            if sent { refresh() }
        }
    }

    private func settleShown(_ arrival: Events.Arrival, sent: [Place: Sent]) {
        guard case .calendars(let listed, _) = arrival else { return }
        let settled = listed.filter { calendar in
            guard shown[calendar.id] != nil, case .saved? = sentShown[Place(calendar)] else { return false }
            return sent[Place(calendar)] == sentShown[Place(calendar)]
        }
        guard !settled.isEmpty else { return }
        for calendar in settled {
            shown[calendar.id] = nil
            sentShown[Place(calendar)] = nil
        }
        keepShown()
        draw()
    }

    #if DEBUG
    static let launchFixture = UserDefaults.standard.string(forKey: "calendarData").map(fixtureCalendars)
    #else
    static let launchFixture: LoadedCalendars? = nil
    #endif
    static var fixture: LoadedCalendars? { launchFixture ?? demoMode.calendars }

    func events(on day: Date) -> [CalendarEvent] {
        rows(in: Calendar.current(in: drawn.zone).dateInterval(of: .day, for: day)!)
    }

    func listed(on day: Date) -> [CalendarEvent] { (events(on: day) + healthStore.listed(on: day)).inDayOrder }

    func rows(in interval: DateInterval) -> [CalendarEvent] {
        let drawn = drawn
        let calendar = Calendar.current(in: drawn.zone)
        return drawn.occurrences.occurrences(in: interval).map { occurrence in
            var row = drawn.rows[occurrence.item]
            row.occurrence = occurrence
            row.start = occurrence.start
            row.end = max(occurrence.end, occurrence.start)
            if row.allDay, row.end == row.start { row.end = calendar.date(byAdding: .day, value: 1, to: row.start)! }
            return row
        }
    }

    func landed(at start: Date) -> CalendarEvent? {
        let starting = rows(in: DateInterval(start: start, duration: 1)).filter { $0.start == start }
        return savedIDs.lazy.compactMap { id in starting.first { $0.id == id } }.first
    }

    func monthWeek(_ week: Int) -> (dates: [Date], timed: [[CalendarEvent]], bars: [AllDayRow.Bar]) {
        _ = drawn
        if let cached = weeks[week] { return cached }
        let dates = columns(of: week, step: 7)
        let events = dates.map { self.events(on: $0).sorted { $0.start < $1.start } }
        let built = (dates, events.map { $0.filter { !$0.inAllDayRow } }, AllDayRow.bars(events.flatMap(\.self), across: dates))
        weeks[week] = built
        return built
    }

    func event(_ row: CalendarEvent) -> Event? {
        row.occurrence.flatMap { drawn.occurrences.event($0, id: row.id, calendar: row.calendar) }
    }

    func open(_ row: CalendarEvent) {
        if row.fromHealth { return healthStore.open(row) }
        if let event = event(row) { open(event, as: row) }
    }

    func open(_ event: Event, as row: CalendarEvent) {
        let times = Sketch(start: row.start, end: row.end, allDay: row.allDay, tone: row.tone, title: row.title)
        sketch = times
        opened = Opened(event: event, times: times)
    }

    var writable: [CalendarListEntry] { loaded.calendars.filter(\.writable) }

    func editable(_ event: Event) -> Bool {
        calendar(of: event)?.canEdit(event) == true
    }

    func editable(_ row: CalendarEvent) -> Bool {
        event(row).map(editable) == true
    }

    static func label(_ calendar: CalendarListEntry, underAccount: Bool = false) -> String {
        guard calendar.primary == true, calendar.name.contains("@") else { return calendar.name }
        if accountStore.calendarAccounts.count < 2 { return "Personal" }
        return underAccount ? "Main calendar" : calendar.name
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

    var home: CalendarListEntry? { home(among: writable) }

    var todoHome: CalendarListEntry? { home(among: writable.filter { !PhoneCalendars.has($0.id) }) }

    private func home(among writable: [CalendarListEntry]) -> CalendarListEntry? {
        let shown = writable.filter(isShown)
        let choices = shown.isEmpty ? writable : shown
        return choices.first { $0.id == chosenHome } ?? choices.first { $0.primary == true } ?? choices.first
    }

    func calendars(of account: Account) -> [CalendarListEntry] {
        loaded.calendars.filter { $0.account == account.id }
    }

    func setHome(_ calendar: CalendarListEntry) {
        let old = chosenHome
        chosenHome = calendar.id
        todoStore.saveSetting(Self.homeKey, calendar.id) { [self] in chosenHome = old }
        if !isShown(calendar) { toggle(calendar) }
    }

    func setWeekStart(_ day: WeekStart) {
        let old = weekStart
        weekStart = day
        todoStore.saveSetting(Self.weekStartKey, String(day.rawValue)) { [self] in weekStart = old }
    }

    var settings: [String: String] {
        var settings: [String: String] = [:]
        settings[Self.homeKey] = chosenHome
        if weekStart != .monday { settings[Self.weekStartKey] = String(weekStart.rawValue) }
        return settings
    }

    func follow(_ settings: [String: String]) {
        if let home = settings[Self.homeKey], home != chosenHome { chosenHome = home }
        if let day = settings[Self.weekStartKey].flatMap(Int.init).flatMap(WeekStart.init), day != weekStart { weekStart = day }
    }

    func redrawAll() {
        weeks = [:]
        draw()
    }

    var homeTone: Tone { Tone(hex: home?.backgroundColor) }

    func draft(at start: Date) -> Bool {
        sketch = Sketch(start: start, end: start + preferences.eventLength, allDay: false, tone: homeTone)
        guard draft() else {
            sketch = nil
            return false
        }
        opened?.reveals = true
        return true
    }

    func duplicate(_ event: Event, at times: Sketch) {
        let own = calendar(of: event).flatMap { $0.writable ? $0 : nil } ?? home
        sketch = times
        sketch?.tone = Tone(hex: EventForm.hex(event.colorId) ?? own?.backgroundColor)
        guard draft(in: own) else {
            (sketch, opened, failure) = (nil, nil, "Connect a calendar first.")
            return
        }
        opened?.copied = event
        opened?.reveals = true
    }

    func draft(in calendar: CalendarListEntry? = nil) -> Bool {
        guard let sketch else { return false }
        guard let calendar = calendar ?? home else {
            accountStore.wantsCalendar = accountStore.needsCalendar
            return false
        }
        let id = calendar.id == ready?.event.calendar ? ready?.id : nil
        ready = nil
        opened = blank(sketch, in: calendar, id: id)
        return opened != nil
    }

    func prepare() {
        guard opened == nil, ready == nil, let home else { return }
        ready = blank(sketch ?? Sketch(start: .now, end: .now + preferences.eventLength, allDay: false, tone: homeTone), in: home)
    }

    func unprepare() { ready = nil }

    private func blank(_ sketch: Sketch, in calendar: CalendarListEntry, id: String? = nil) -> Opened? {
        var edit = EventEdit()
        edit.id = id ?? Self.newID
        edit.title = ""
        edit.start = sketch.start
        edit.end = sketch.end
        edit.allDay = sketch.allDay
        edit.startZone = drawn.zone
        guard let change = try? loaded.creating(edit, in: calendar.id, zone: drawn.zone) else { return nil }
        return Opened(event: change.added[0], times: sketch, new: true)
    }

    func create(_ draft: Event, _ edit: EventEdit) {
        var edit = edit
        edit.id = draft.id
        guard let calendar = edit.calendar ?? draft.calendar else { return }
        if isOutlook(calendar) { (edit.guestsCanModify, edit.guestsCanInviteOthers) = (nil, nil) }
        create(edit, in: calendar)
    }

    func add(_ edit: EventEdit, in calendar: CalendarListEntry) -> String? {
        let id = Self.newID
        var edit = edit
        edit.id = id
        edit.visibility = calendar.accessRole == .writerWithoutPrivateAccess ? .default : .private
        edit.startZone = drawn.zone
        edit = edit.saved(in: calendar.id)
        let added = commit(.create(edit, calendar: calendar.id)) { [edit] in try $0.creating(edit, in: calendar.id, zone: $1) }
        return added.map { _ in id }
    }

    func openBlocks(of todo: Todo) -> [Event] {
        loaded.events.filter { event in
            event.todo == todo.id && rules(of: event).isEmpty && editable(event) && (todo.repeat == nil || !(todoStore.checked[event.id] ?? event.done))
        }
    }

    func block(of todo: Todo) -> Event? {
        let blocks = openBlocks(of: todo)
        return blocks.first { calendar(of: $0).map(isShown) == true } ?? blocks.first ?? turn(of: todo)
    }

    func turn(of todo: Todo) -> Event? {
        guard let due = todo.due, let next = try? todo.repeat?.next(after: due, in: .current) else { return nil }
        let series = Set(loaded.events.filter { $0.todo == todo.id && $0.recurrence?.isEmpty == false }.map(\.id))
        guard !series.isEmpty else { return nil }
        let items = loaded.events.filter { series.contains($0.id) || $0.recurringEventId.map(series.contains) == true }
        let day = Calendar.current.startOfDay(for: due.start), occurrences = Occurrences(items, zone: drawn.zone)
        let window = DateInterval(start: day, end: max(Calendar.current.startOfDay(for: next.start), day + 86_400))
        return occurrences.occurrences(in: window).first { $0.start >= day }.map(occurrences.event).flatMap { editable($0) ? $0 : nil }
    }

    func mark(_ event: Event, done: Bool) {
        guard editable(event) else { return }
        var edit = EventEdit()
        edit.mark(done: done)
        _ = save(event, .edit(edit), scope: .this, undo: nil)
    }

    func length(of todo: Todo) -> TimeInterval {
        guard let block = block(of: todo), !block.start.isDay else { return todo.blockLength }
        return block.end.instant(in: drawn.zone).timeIntervalSince(block.start.instant(in: drawn.zone))
    }

    func time(of todo: Todo) -> DateComponents? {
        guard let block = block(of: todo), !block.start.isDay else { return nil }
        return Calendar.current.dateComponents(in: drawn.zone, from: block.start.instant(in: drawn.zone))
    }

    func schedule(_ todo: Todo) async {
        let guess = await TodoJudge.guess(for: todo)
        guard var todo = todoStore.todos.first(where: { $0.id == todo.id }), schedulable(todo) else { return }
        if todo.estimateMinutes == nil, time(of: todo) != nil { todo.estimateMinutes = Int(length(of: todo) / 60) }
        let range = DateInterval(start: .now, duration: Self.scheduledAhead)
        guard let time = todo.slot(in: range, busy: busy(in: range), hours: preferences.saved.workingHours, guess: guess, zone: .current) else {
            return failure = "No free time for this to-do."
        }
        let day = Due.name(time.start), clock = time.start.clock(in: .current, short: true), allDay = todo.estimateMinutes == 1440
        block(todo, at: time.start, length: allDay ? 86_400 : time.duration, undo: allDay ? day : "\(day), \(clock)")
    }

    private func busy(in range: DateInterval) -> [DateInterval] {
        let owned = Set(loaded.calendars.filter(\.owned).map(\.id)).union(phoneCalendars.listed.mine)
        return Occurrences(loaded.events.filter { $0.calendar.map(owned.contains) == true }, zone: .current).busy(in: range)
    }

    func schedulable(_ todo: Todo) -> Bool {
        todoHome != nil && !todoStore.isDone(todo) && block(of: todo).map { $0.end.instant(in: drawn.zone) <= .now } ?? true
    }

    func plan(_ todo: Todo, reminders: [Int]? = nil) {
        if let removal = removals.removeValue(forKey: todo.id), writes.withdraw(removal) { redrawLoaded() }
        guard todo.parentId == nil, !todoStore.isDone(todo), !loaded.events.contains(where: { $0.todo == todo.id && $0.inSeries }) else { return }
        let block = block(of: todo)
        guard let due = todo.due else {
            guard let block, save(block, .delete, scope: .this) != nil else { return }
            removals[todo.id] = undoable?.id
            return undoable = nil
        }
        guard todoHome != nil, block.map(self.due(of:)) != due else { return }
        self.block(todo, at: due.start, length: due.timed ? nil : 86_400, reminders: reminders, quiet: true)
    }

    func unplan(_ todo: Todo) {
        for block in loaded.events where block.todo == todo.id && block.recurringEventId == nil && editable(block) { _ = save(block, .delete, scope: .this, undo: nil) }
    }

    private func due(of block: Event) -> Due { Due(block.start.instant(in: drawn.zone), timed: !block.start.isDay) }

    private func follow(_ edit: EventEdit?, of block: Event) {
        guard edit == nil || edit?.start != nil || edit?.allDay != nil, !block.inSeries, let todo = todoStore.todo(block.todo), todo.repeat == nil, let old = todo.due else { return }
        let before = due(of: block)
        guard old.matches(before.start, timed: before.timed) else { return }
        let new = edit.map { Due($0.start ?? before.start, timed: !($0.allDay ?? block.start.isDay)) }
        guard new != old else { return }
        todoStore.redate(todo.id, to: new)
        undoing = { todoStore.redate(todo.id, to: old) }
    }

    func block(_ todo: Todo, at start: Date, length: TimeInterval? = nil, reminders: [Int]? = nil, undo: String? = nil, quiet: Bool = false) {
        let length = length ?? self.length(of: todo), allDay = length == 86_400
        let start = allDay ? Calendar.current.startOfDay(for: start) : start
        let end = allDay ? Calendar.current.date(byAdding: .day, value: 1, to: start)! : start + length
        var edit = EventEdit()
        if let block = block(of: todo) {
            let old = (block.start.instant(in: drawn.zone), block.end.instant(in: drawn.zone), block.start.isDay)
            edit.setTimes(start: start, end: end, allDay: allDay, from: old, zone: drawn.zone)
            if let calendar = calendar(of: block), !isShown(calendar) { toggle(calendar) }
            let landing = save(block, .edit(edit), scope: .this, undo: quiet ? nil : undo ?? "Event changed")
            if undo == nil, !quiet { land(landing) }
            return
        }
        edit.start = start
        edit.end = end
        guard let calendar = todoHome else {
            if accountStore.needsCalendar { accountStore.wantsCalendar = true } else { failure = "Connect Google or Outlook to schedule to-dos." }
            return land(nil)
        }
        edit.id = Self.newID
        edit.allDay = allDay
        edit.startZone = drawn.zone
        edit.visibility = calendar.accessRole == .writerWithoutPrivateAccess ? .default : .private
        edit.recurrence = todo.due?.start == start ? todo.repeat.map { ["RRULE:" + $0.rule] } : nil
        edit.reminders = reminders.map { Event.Reminders(useDefault: false, overrides: $0.compactMap { Reminder(argument: "popup:\($0)") }) }
        edit.block(todo)
        create(edit, in: calendar.id, undo: undo)
    }

    private func land(_ landing: Int?) {
        if let landing { sketch?.landing = landing } else { sketch = nil }
    }

    private func create(_ edit: EventEdit, in calendar: String, undo: String? = nil) {
        let edit = edit.saved(in: calendar)
        let landing = commit(.create(edit, calendar: calendar), undo: undo) { try $0.creating(edit, in: calendar, zone: $1) }
        if undo == nil { land(landing) }
    }

    func move(_ row: CalendarEvent, to start: Date, _ end: Date, allDay: Bool? = nil, done: @escaping (Int?) -> Void) {
        guard let event = event(row) else { return done(nil) }
        var edit = EventEdit()
        edit.setTimes(start: start, end: end, allDay: allDay ?? row.allDay, from: (row.start, row.end, row.allDay), zone: drawn.zone)
        change(event, edit, done: done)
    }

    func change(_ event: Event, _ edit: EventEdit, done: @escaping (Int?) -> Void = { _ in }) {
        var edit = edit.saved(in: event.calendar)
        edit.displayZone = drawn.zone
        perform(.edit(edit), on: event, scopes: loaded.scopes(for: event, edit: edit, zone: drawn.zone), done: done)
    }

    func delete(_ event: Event, done: @escaping (Int?) -> Void) {
        perform(.delete, on: event, scopes: loaded.scopes(for: event, edit: nil, zone: drawn.zone), done: done)
    }

    func change(_ event: Event, _ edit: EventEdit?, across scope: Scope) throws(SiriError) -> String {
        guard editable(event) else { throw .readOnly }
        guard loaded.latest(event).otherGuests.isEmpty else { throw .guests }
        var edit = edit
        edit?.displayZone = drawn.zone
        let scopes = loaded.scopes(for: event, edit: edit, zone: drawn.zone)
        let series = event.recurringEventId ?? event.id
        let wanted = event.recurringEventId == nil ? .this : scope == .following && !scopes.contains(.following) ? .all : scope
        guard scopes.contains(wanted) else { throw .wrongScope }
        let tail = wanted == .following && edit != nil ? Self.newID : nil
        edit?.id = tail
        let action = edit.map(Action.edit) ?? .delete
        guard save(event, action, scope: wanted) != nil else { throw .unsaved }
        return tail ?? series
    }

    func canAnswer(_ event: Event) -> Bool {
        calendar(of: event)?.accessRole == .owner && event.invited
    }

    func respond(to event: Event, _ response: Event.Response, comment: String? = nil, done: @escaping (Int?) -> Void = { _ in }) {
        if event.recurringEventId == nil, event.myAnswer == response, comment == nil { return }
        let scopes = loaded.scopes(for: event, edit: nil, zone: drawn.zone).filter { $0 != .following }
        perform(.respond(response, comment: comment), on: event, scopes: scopes, done: done)
    }

    private func perform(_ action: Action, on event: Event, scopes: [Scope], done: @escaping (Int?) -> Void) {
        if event.recurringEventId == nil {
            confirm(action, on: event, scope: .this, done: done)
        } else {
            asking = Question(event: event, action: action, done: done, scopes: scopes)
        }
    }

    func answer(_ scope: Scope?) {
        guard let question = asking else { return }
        asking = nil
        guard let scope else { return question.done(nil) }
        confirm(question.action, on: question.event, scope: scope, done: question.done)
    }

    private func confirm(_ action: Action, on event: Event, scope: Scope, done: @escaping (Int?) -> Void) {
        if guestNews(of: action, on: event, scope: scope) != nil {
            askingGuests = GuestQuestion(event: event, action: action, scope: scope, done: done)
        } else {
            done(save(event, action, scope: scope))
        }
    }

    private func guestNews(of action: Action, on event: Event, scope: Scope) -> GuestNews? {
        switch action {
        case .edit(let edit): loaded.guestNews(of: event, scope: scope, edit: edit, zone: drawn.zone)
        case .delete: loaded.guestNews(of: event, scope: scope, edit: nil, zone: drawn.zone)
        case .respond: nil
        }
    }

    func answerGuests(_ notify: Notify?) {
        guard let question = askingGuests else { return }
        askingGuests = nil
        question.done(notify.flatMap { save(question.event, question.action, scope: question.scope, notify: $0) })
    }

    private func save(_ event: Event, _ action: Action, scope: Scope, notify: Notify? = nil, undo: String? = "Event changed") -> Int? {
        guard let calendar = event.calendar else { return nil }
        switch action {
        case .edit(var edit):
            if scope == .following { edit.id = edit.id ?? Self.newID }
            if let notify { edit.notify = notify }
            edit = edit.saved(in: calendar)
            let saved = commit(.edit(event.id, calendar: calendar, scope: scope, edit), undo: undo) {
                try $0.editing(event, scope: scope, edit, zone: $1)
            }
            if saved != nil { follow(edit, of: event) }
            return saved
        case .delete:
            let saved = commit(.delete(event.id, calendar: calendar, scope: scope, notify: notify ?? .none), undo: undo.map { _ in "Event deleted" }) {
                try $0.deleting(event, scope: scope, zone: $1)
            }
            if saved != nil { follow(nil, of: event) }
            return saved
        case .respond(let response, let comment):
            return commit(.respond(event.id, calendar: calendar, scope: scope, response, comment: comment)) { loaded, _ in
                try loaded.answering(event, scope: scope, response, comment: comment)
            }
        }
    }

    func saveAndMail(_ write: EventWrite) {
        mailing = nil
        undoable = nil
        writes.releaseHeld()
        writes.add(write)
        redrawLoaded()
    }

    func undo() {
        guard let undoable else { return }
        self.undoable = nil
        if undoable.discarded {
            undoing?()
        } else if writes.withdraw(undoable.id) {
            redrawLoaded()
            undoing?()
        }
        undoing = nil
    }

    func discard(_ text: String, undo: @escaping () -> Void) {
        todoStore.undoable = nil
        writes.releaseHeld()
        discards += 1
        undoable = Undoable(id: discards, text: text, discarded: true)
        undoing = undo
    }

    func finishInBackground() {
        endBackground()
        save(after: .zero)
        background = UIApplication.shared.beginBackgroundTask { self.endBackground() }
        Task {
            await finishSending(within: .seconds(20))
            endBackground()
        }
    }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    private func redrawLoaded() {
        var latest = synced
        calendarStore.changes.apply(to: &latest)
        phoneCalendars.listed.add(to: &latest)
        for change in writes.changes { latest.apply(change) }
        loaded = latest
        todoStore.settle(loaded.events)
        if let event = opened?.event { opened?.event = loaded.latest(event) }
        version += 1
        draw()
    }

    func update(refreshing: Bool = false, _ change: (inout LoadedCalendars) -> Void = { _ in }) {
        change(&synced)
        redrawLoaded()
        if refreshing || filling != nil { refresh() }
    }

    private func commit(
        _ call: EventWrite.Call, undo text: String? = nil, _ planned: (LoadedCalendars, TimeZone) throws -> LoadedCalendars.Change
    ) -> Int? {
        let change: LoadedCalendars.Change
        do {
            change = try planned(loaded, drawn.zone)
        } catch {
            Self.log.error("Planning a change failed: \(error.localizedDescription)")
            failure = call.failure
            draw()
            return nil
        }
        todoStore.undoable = nil
        savedIDs = change.added.map(\.id).reversed()
        writes.releaseHeld()
        let id = writes.add(EventWrite(call, change: change), heldFor: text.map { _ in Self.undoTime })
        undoable = text.map { Undoable(id: id, text: $0) }
        undoing = nil
        redrawLoaded()
        return version
    }

    func look(at interval: DateInterval) {
        if interval != visible, loading != nil, filling == nil, updates.needsRefresh() { refresh() }
        visible = interval
        healthStore.look(at: interval)
        drawn.occurrences.warm(around: interval)
    }

    func load() async {
        let task = Task {
            let launching = !hasRead
            await readSaved()
            guard !Task.isCancelled else { return }
            if Self.fixture != nil { return await phoneCalendars.load() }
            if !launching { Task { await phoneCalendars.load() } }
            do {
                try await updates.watch(moneta.events, todos: { Task { await todoStore.load() } }) { self.refresh() }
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

    func readSaved() async {
        guard !hasRead else { return }
        let started = session
        let task = reading ?? Task {
            async let todos: Void = todoStore.showSaved()
            let limit = Duration.seconds(EKEventStore.authorizationStatus(for: .event) == .fullAccess ? 10 : 1)
            async let phone: Void = work(atMost: limit) { await phoneCalendars.load() }
            await readCache(in: started)
            _ = await (todos, phone)
            guard session == started else { return }
            (hasRead, reading) = (true, nil)
            redrawLoaded()
        }
        reading = task
        await task.value
    }

    private func readCache(in started: Int) async {
        if let fixture = Self.fixture { return synced = fixture }
        try? FileManager.default.removeItem(at: .cachesDirectory.appending(path: "events.json"))
        do {
            let cached = try await cache.read()
            guard session == started else { return }
            synced = cached
            redrawLoaded()
        } catch {
            Self.log.error("Reading the saved events failed: \(error.localizedDescription)")
            if session == started { clearCache() }
        }
    }

    private func clearCache() {
        do {
            try cache.clear()
        } catch {
            Self.log.error("Clearing the saved events failed: \(error.localizedDescription)")
        }
    }

    func refreshInBackground() async -> Bool {
        await readSaved()
        let saved = !synced.calendars.isEmpty
        await phoneCalendars.load()
        refresh()
        let task = filling
        await withTaskCancellationHandler { await task?.value } onCancel: { task?.cancel() }
        return saved
    }

    private func refresh() {
        writes.resume()
        calendarStore.changes.resume()
        sendShown()
        refill = true
        guard filling == nil, Self.fixture == nil else { return }
        let started = session
        filling = Task {
            await readSaved()
            while refill, session == started {
                refill = false
                let sent = writes.sent, sentCalendars = calendarStore.changes.sent, sentShown = sentShown
                do {
                    for try await arrival in moneta.events.everyCalendar(cachedIn: cache) {
                        guard session == started else { return }
                        let changed = synced.add(arrival)
                        if changed, case .unavailable = arrival { Task { await accountStore.load() } }
                        let confirmed = writes.confirm(sent, by: arrival)
                        let settled = calendarStore.changes.confirm(sentCalendars, by: arrival)
                        settleShown(arrival, sent: sentShown)
                        if changed || confirmed || settled { redrawLoaded() }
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
        healthStore.groupByDay()
        draw()
    }

    var hasUnsent: Bool { writes.hasUnsent || calendarStore.changes.hasUnsent || todoStore.hasUnsent }

    func finishSending(within limit: Duration = .seconds(5)) async {
        undoable = nil
        writes.releaseHeld()
        calendarStore.changes.resume()
        async let calendars: Void = calendarStore.changes.finishSending(within: limit)
        async let todos: Void = todoStore.finishSending(within: limit)
        await writes.finishSending(within: limit)
        _ = await (calendars, todos)
    }

    func readUnsent() {
        writes.reload()
        calendarStore.changes.reload()
        redrawLoaded()
    }

    func clear() {
        session += 1
        mailing = nil
        loading?.cancel()
        loading = nil
        filling?.cancel()
        filling = nil
        refill = false
        writes.stop()
        (hasRead, reading) = (false, nil)
        saving?.cancel()
        synced = LoadedCalendars()
        loaded = synced
        sendingShown?.cancel()
        sendingShown = nil
        sentShown = [:]
        shown = [:]
        UserDefaults.standard.removeObject(forKey: Self.shownKey)
        chosenHome = nil
        weekStart = .monday
        drawing?.cancel()
        drawing = nil
        redraw = false
        drawn = Drawn()
        (opened, ready) = (nil, nil)
        asking = nil
        askingGuests = nil
        undoable = nil
        lifted = nil
        sketch = nil
        clearCache()
    }

    func finishDrawing() async -> Bool {
        await readSaved()
        await drawing?.value
        return drawn.version == version
    }

    private func draw() {
        redraw = true
        guard hasRead, drawing == nil else { return }
        drawing = Task {
            while redraw {
                redraw = false
                let shown = Set(loaded.calendars.filter(isShown).map(\.id))
                let stamp = version
                let hides = !preferences.saved.finishedTodos
                let finished = hides ? Set(todoStore.todos.filter { $0.repeat == nil && todoStore.isDone($0) }.map(\.id)) : []
                let repeating = Set(todoStore.todos.filter { $0.repeat != nil }.map(\.id))
                guard var next = try? await Self.build(loaded, shown, preferences.saved.events, finished, todoStore.blockChanges, repeating, todoStore.checked, hides, .current, visible), !Task.isCancelled else { return }
                next.version = stamp
                drawn = next
                if let landing = sketch?.landing, stamp >= landing { sketch = nil }
                next.occurrences.warm(around: visible)
            }
            drawing = nil
            save()
        }
    }

    private func save(after delay: Duration = saveDelay) {
        guard hasRead, Self.fixture == nil else { return }
        saving?.cancel()
        let occurrences = drawn.occurrences, window = DateInterval(start: .now - Self.savedBefore, end: .now + Self.savedAfter)
        saving = Task {
            try? await Task.sleep(for: delay)
            await Self.save(occurrences, in: window)
        }
    }

    @concurrent private static func save(_ occurrences: Occurrences, in window: DateInterval) async {
        guard !Task.isCancelled else { return }
        await firstFrame.save(occurrences.items(in: window), as: .events)
    }

    @concurrent private static func build(_ loaded: LoadedCalendars, _ shown: Set<String>, _ choices: ShownEvents, _ finished: Set<String>, _ blocks: BlockChanges, _ repeating: Set<String>, _ checked: [String: Bool], _ hides: Bool, _ zone: TimeZone, _ visible: DateInterval) async throws -> Drawn {
        func isPast(_ item: Event) -> Bool { (checked[item.id] ?? item.done) && item.todo.map(repeating.contains) == true }
        let items = loaded.events(shownIn: shown, with: choices, finished: finished, blocks: blocks).compactMap { item in
            !hides || !isPast(item) ? item : item.inSeries ? item.cancelled : nil
        }
        try Task.checkCancellation()
        let drawn = Drawn(items, zone: zone, isPast: isPast)
        try Task.checkCancellation()
        _ = drawn.occurrences.occurrences(in: visible)
        try Task.checkCancellation()
        return drawn
    }

    private static var newID: String { UUID().uuidString.lowercased().replacing("-", with: "") }
}

extension EventWrite.Call {
    fileprivate var failure: String {
        switch self {
        case .create: "Couldn't create the event."
        case .edit: "Couldn't save the change."
        case .delete: "Couldn't delete the event."
        case .respond: "Couldn't send your answer."
        }
    }
}
