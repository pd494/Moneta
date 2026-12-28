import Foundation
import Testing

@testable import Moneta

private let la = TimeZone(identifier: "America/Los_Angeles")!

private func local(_ text: String) -> Date { at(text, la.identifier) }

struct SeriesChange: Sendable {
    enum Action: Sendable { case edit(EventEdit), delete }

    let day: String
    let scope: Scope
    let action: Action

    static func move(_ day: String, _ scope: Scope, to start: String, _ configure: (inout EventEdit) -> Void = { _ in }) -> SeriesChange {
        SeriesChange(day: day, scope: scope, action: .edit(MonetaEndToEndTests.edit { $0.start = local(start); configure(&$0) }))
    }

    static func edit(_ day: String, _ scope: Scope, _ configure: (inout EventEdit) -> Void) -> SeriesChange {
        SeriesChange(day: day, scope: scope, action: .edit(MonetaEndToEndTests.edit(configure)))
    }

    static func delete(_ day: String, _ scope: Scope) -> SeriesChange { SeriesChange(day: day, scope: scope, action: .delete) }
}

struct SeriesCase: Sendable, CustomTestStringConvertible {
    let name: String
    var start = "2031-01-06 09:00"
    var end = "2031-01-06 10:00"
    var rule = "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5"
    var allDay = false
    let changes: [SeriesChange]

    var testDescription: String { name }
}

private let pastTheNext = SeriesChange.move("2031-01-13 09:00", .this, to: "2031-01-21 11:00")
private let renamed = SeriesChange.edit("2031-01-20 09:00", .this) { $0.title = "Moneta repeat own"; $0.location = "Room 9" }
private let dropped = SeriesChange.delete("2031-01-27 09:00", .this)

private let cases = [
    SeriesCase(name: "one past the next, rename all", changes: [pastTheNext, .edit("2031-01-06 09:00", .all) { $0.title = "Moneta repeat new" }]),
    SeriesCase(name: "one past the next, rename all from it", changes: [pastTheNext, .edit("2031-01-21 11:00", .all) { $0.title = "Moneta repeat new" }]),
    SeriesCase(name: "one past the next, retime all", changes: [pastTheNext, .move("2031-01-06 09:00", .all, to: "2031-01-06 10:00")]),
    SeriesCase(name: "one past the next, retime all from it", changes: [pastTheNext, .move("2031-01-21 11:00", .all, to: "2031-01-21 12:00")]),
    SeriesCase(name: "one past the next, move all a day", changes: [pastTheNext, .move("2031-01-06 09:00", .all, to: "2031-01-07 09:00")]),
    SeriesCase(name: "one past the next, lengthen all", changes: [pastTheNext, .edit("2031-01-06 09:00", .all) { $0.end = local("2031-01-06 10:30") }]),
    SeriesCase(name: "one past the next, delete all", changes: [pastTheNext, .delete("2031-01-06 09:00", .all)]),
    SeriesCase(name: "one past the next, delete from the next", changes: [pastTheNext, .delete("2031-01-20 09:00", .following)]),
    SeriesCase(name: "one past the next, delete from it", changes: [pastTheNext, .delete("2031-01-21 11:00", .following)]),
    SeriesCase(name: "one past the next, rename from the next", changes: [pastTheNext, .edit("2031-01-20 09:00", .following) { $0.title = "Moneta repeat new" }]),
    SeriesCase(name: "one past the next, rename from it", changes: [pastTheNext, .edit("2031-01-21 11:00", .following) { $0.title = "Moneta repeat new" }]),
    SeriesCase(name: "one past the next, retime from it", changes: [pastTheNext, .move("2031-01-21 11:00", .following, to: "2031-01-21 13:00")]),
    SeriesCase(name: "one past the next, move from the next", changes: [pastTheNext, .move("2031-01-20 09:00", .following, to: "2031-01-22 09:00")]),
    SeriesCase(name: "one onto the next, retime all", changes: [
        .move("2031-01-13 09:00", .this, to: "2031-01-20 09:00"), .move("2031-01-06 09:00", .all, to: "2031-01-06 10:00"),
    ]),
    SeriesCase(name: "one onto the next and back", changes: [
        .move("2031-01-13 09:00", .this, to: "2031-01-20 12:00"), .move("2031-01-20 12:00", .this, to: "2031-01-13 09:00"),
    ]),
    SeriesCase(name: "one past the next, then deleted, rename all", changes: [
        pastTheNext, .delete("2031-01-21 11:00", .this), .edit("2031-01-06 09:00", .all) { $0.title = "Moneta repeat new" },
    ]),
    SeriesCase(name: "one past the next, then deleted, retime all", changes: [
        pastTheNext, .delete("2031-01-21 11:00", .this), .move("2031-01-06 09:00", .all, to: "2031-01-06 10:00"),
    ]),
    SeriesCase(name: "own title, moved and deleted, new days for all", changes: [
        pastTheNext, renamed, dropped, .edit("2031-01-06 09:00", .all) { $0.recurrence = ["RRULE:FREQ=WEEKLY;COUNT=8;BYDAY=MO,WE"] },
    ]),
    SeriesCase(name: "own title, moved and deleted, every two weeks", changes: [
        pastTheNext, renamed, dropped, .edit("2031-01-06 09:00", .all) { $0.recurrence = ["RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=5;BYDAY=MO"] },
    ]),
    SeriesCase(name: "own title, moved and deleted, repeat off for all", changes: [
        pastTheNext, renamed, dropped, .edit("2031-01-06 09:00", .all) { $0.recurrence = [] },
    ]),
    SeriesCase(name: "first with its own title, repeat off for all", changes: [
        .edit("2031-01-06 09:00", .this) { $0.title = "Moneta repeat own" }, .edit("2031-01-13 09:00", .all) { $0.recurrence = [] },
    ]),
    SeriesCase(name: "own title, moved and deleted, ends after two", changes: [
        pastTheNext, renamed, dropped, .edit("2031-01-06 09:00", .all) { $0.ends = .after(2) },
    ]),
    SeriesCase(name: "own title, moved and deleted, ends before the moved one", changes: [
        pastTheNext, renamed, dropped, .edit("2031-01-06 09:00", .all) { $0.ends = .on(DateComponents(year: 2031, month: 1, day: 8)) },
    ]),
    SeriesCase(name: "own title, moved and deleted, retime all", changes: [pastTheNext, renamed, dropped, .move("2031-01-06 09:00", .all, to: "2031-01-06 10:00")]),
    SeriesCase(name: "own title, moved and deleted, another zone for all", changes: [
        pastTheNext, renamed, dropped, .edit("2031-01-06 09:00", .all) { $0.startZone = TimeZone(identifier: "Europe/London"); $0.endZone = $0.startZone },
    ]),
    SeriesCase(name: "one longer, one moved, lengthen all", changes: [
        pastTheNext, .edit("2031-01-20 09:00", .this) { $0.end = local("2031-01-20 11:00") }, .edit("2031-01-06 09:00", .all) { $0.end = local("2031-01-06 10:30") },
    ]),
    SeriesCase(name: "every day, one moved and one renamed, move all a day", rule: "RRULE:FREQ=DAILY;COUNT=5", changes: [
        .move("2031-01-08 09:00", .this, to: "2031-01-09 11:00"), .edit("2031-01-09 09:00", .this) { $0.title = "Moneta repeat own" },
        .move("2031-01-06 09:00", .all, to: "2031-01-07 09:00"),
    ]),
    SeriesCase(name: "every day, one moved earlier and one longer, move all a day", rule: "RRULE:FREQ=DAILY;COUNT=5", changes: [
        .move("2031-01-08 09:00", .this, to: "2031-01-06 12:00"), .edit("2031-01-09 09:00", .this) { $0.end = local("2031-01-09 11:00") },
        .move("2031-01-06 09:00", .all, to: "2031-01-07 09:00"),
    ]),
    SeriesCase(name: "every day all-day, one moved, move all a day", start: "2031-01-06", end: "2031-01-07", rule: "RRULE:FREQ=DAILY;COUNT=5", allDay: true, changes: [
        .move("2031-01-08", .this, to: "2031-01-10"), .move("2031-01-06", .all, to: "2031-01-07"),
    ]),
    SeriesCase(name: "last one past the end, split before it", rule: "RRULE:FREQ=WEEKLY;UNTIL=20310204T075959Z;BYDAY=MO", changes: [
        .move("2031-02-03 09:00", .this, to: "2031-02-12 09:00"), .edit("2031-01-20 09:00", .following) { $0.title = "Moneta repeat new" },
    ]),
    SeriesCase(name: "last one past the end, retime all", rule: "RRULE:FREQ=WEEKLY;UNTIL=20310204T075959Z;BYDAY=MO", changes: [
        .move("2031-02-03 09:00", .this, to: "2031-02-12 09:00"), .move("2031-01-06 09:00", .all, to: "2031-01-06 10:00"),
    ]),
    SeriesCase(name: "all moved past the end date", rule: "RRULE:FREQ=WEEKLY;UNTIL=20310204T075959Z;BYDAY=MO", changes: [
        .move("2031-01-06 09:00", .all, to: "2031-01-09 09:00"),
    ]),
    SeriesCase(name: "first past the second, retime all", changes: [
        .move("2031-01-06 09:00", .this, to: "2031-01-14 09:00"), .move("2031-01-13 09:00", .all, to: "2031-01-13 10:00"),
    ]),
    SeriesCase(name: "first past the second, delete from the second", changes: [
        .move("2031-01-06 09:00", .this, to: "2031-01-14 09:00"), .delete("2031-01-13 09:00", .following),
    ]),
    SeriesCase(name: "first deleted, rename all", changes: [.delete("2031-01-06 09:00", .this), .edit("2031-01-13 09:00", .all) { $0.title = "Moneta repeat new" }]),
    SeriesCase(name: "first deleted, retime all", changes: [.delete("2031-01-06 09:00", .this), .move("2031-01-13 09:00", .all, to: "2031-01-13 10:00")]),
    SeriesCase(name: "last deleted, rename from the fourth", changes: [.delete("2031-02-03 09:00", .this), .edit("2031-01-27 09:00", .following) { $0.title = "Moneta repeat new" }]),
    SeriesCase(name: "last alone, following", changes: [.move("2031-02-03 09:00", .following, to: "2031-02-04 09:00")]),
    SeriesCase(name: "monthly on the 31st, one into the next month, retime all", start: "2031-01-31 09:00", end: "2031-01-31 10:00", rule: "RRULE:FREQ=MONTHLY;BYMONTHDAY=31;COUNT=4", changes: [
        .move("2031-03-31 09:00", .this, to: "2031-06-02 09:00"), .move("2031-01-31 09:00", .all, to: "2031-01-31 10:00"),
    ]),
    SeriesCase(name: "monthly on the 31st, from the second to the 30th", start: "2031-01-31 09:00", end: "2031-01-31 10:00", rule: "RRULE:FREQ=MONTHLY;BYMONTHDAY=31;COUNT=4", changes: [
        .move("2031-03-31 09:00", .following, to: "2031-03-30 09:00"),
    ]),
    SeriesCase(name: "monthly on the 31st without a day in the rule", start: "2031-01-31 09:00", end: "2031-01-31 10:00", rule: "RRULE:FREQ=MONTHLY;COUNT=4", changes: [
        .move("2031-01-31 09:00", .all, to: "2031-01-29 09:00"),
    ]),
    SeriesCase(name: "last Friday, from the second a day later", start: "2031-01-31 09:00", end: "2031-01-31 10:00", rule: "RRULE:FREQ=MONTHLY;BYDAY=-1FR;COUNT=4", changes: [
        .move("2031-02-28 09:00", .this, to: "2031-03-28 11:00"), .move("2031-03-28 09:00", .following, to: "2031-03-27 09:00"),
    ]),
    SeriesCase(name: "yearly on Feb 29", start: "2032-02-29 09:00", end: "2032-02-29 10:00", rule: "RRULE:FREQ=YEARLY;COUNT=3", changes: [
        .move("2036-02-29 09:00", .this, to: "2036-03-01 09:00"), .edit("2032-02-29 09:00", .all) { $0.title = "Moneta repeat new" },
    ]),
    SeriesCase(name: "yearly on Feb 29, all to Feb 28", start: "2032-02-29 09:00", end: "2032-02-29 10:00", rule: "RRULE:FREQ=YEARLY;COUNT=3", changes: [
        .move("2032-02-29 09:00", .all, to: "2032-02-28 09:00"),
    ]),
    SeriesCase(name: "across the clock change, one moved, retime all", start: "2031-03-07 02:30", end: "2031-03-07 03:00", rule: "RRULE:FREQ=DAILY;COUNT=5", changes: [
        .move("2031-03-08 02:30", .this, to: "2031-03-10 08:00"), .move("2031-03-07 02:30", .all, to: "2031-03-07 04:00"),
    ]),
    SeriesCase(name: "two-day all-day, one past the next, move all a day", start: "2031-01-06", end: "2031-01-08", allDay: true, changes: [
        .move("2031-01-13", .this, to: "2031-01-21"), .move("2031-01-06", .all, to: "2031-01-07"),
    ]),
    SeriesCase(name: "two-day all-day, one past the next, rename from the next", start: "2031-01-06", end: "2031-01-08", allDay: true, changes: [
        .move("2031-01-13", .this, to: "2031-01-21"), .edit("2031-01-20", .following) { $0.title = "Moneta repeat new" },
    ]),
    SeriesCase(name: "over midnight, one past the next, lengthen from the next", start: "2031-01-06 22:00", end: "2031-01-07 02:00", changes: [
        .move("2031-01-13 22:00", .this, to: "2031-01-21 23:00"), .edit("2031-01-20 22:00", .following) { $0.end = local("2031-01-21 03:00") },
    ]),
]

private actor Phone {
    let events: Events
    let cache = EventCache(LocalDatabase())
    private var made: Set<String>
    private(set) var loaded = LoadedCalendars()

    init(_ events: Events, series: String) {
        self.events = events
        made = [series]
    }

    func sync() async throws {
        for try await arrival in events.everyCalendar(cachedIn: cache) { loaded.add(arrival) }
    }

    func add(_ id: String) { made.insert(id) }

    func shown(_ loaded: LoadedCalendars) -> (occurrences: Occurrences, slots: [Occurrences.Occurrence]) {
        let events = loaded.events.filter { $0.calendar == testCalendar && (made.contains($0.id) || made.contains($0.recurringEventId ?? "")) }
        let occurrences = Occurrences(events, zone: la)
        return (occurrences, occurrences.occurrences(in: DateInterval(start: local("2031-01-01"), end: local("2045-01-01"))))
    }

    func lines(_ loaded: LoadedCalendars) -> [String] {
        let shown = shown(loaded)
        return shown.slots.map { Self.line($0.start, $0.end, shown.occurrences.event($0).summary) }.sorted()
    }

    func onGoogle() async throws -> [String] {
        let listed = try await events.list(in: [testCalendar], from: local("2031-01-01"), to: local("2045-01-01"))
        return listed.filter { made.contains($0.id) || made.contains($0.recurringEventId ?? "") }
            .map { Self.line($0.start.instant(in: la), $0.end.instant(in: la), $0.summary) }.sorted()
    }

    func write(_ change: SeriesChange) throws -> (write: EventWrite, planned: LoadedCalendars) {
        let shown = shown(loaded)
        let slot = try #require(shown.slots.first { $0.start == local(change.day) }, "nothing starts at \(change.day)")
        let event = shown.occurrences.event(slot)
        let planned: LoadedCalendars.Change
        let call: EventWrite.Call
        switch change.action {
        case .edit(var edit):
            edit.displayZone = la
            if change.scope == .following {
                let id = UUID().uuidString.lowercased().replacing("-", with: "")
                edit.id = id
                add(id)
            }
            planned = try loaded.editing(event, scope: change.scope, edit, zone: la)
            call = .edit(event.id, calendar: testCalendar, scope: change.scope, edit)
        case .delete:
            planned = try loaded.deleting(event, scope: change.scope, zone: la)
            call = .delete(event.id, calendar: testCalendar, scope: change.scope, notify: .none)
        }
        var next = loaded
        next.apply(planned)
        return (EventWrite(call, change: planned), next)
    }

    func ids() -> Set<String> { made }

    private static func line(_ start: Date, _ end: Date, _ title: String?) -> String {
        let style = Date.ISO8601FormatStyle(timeZone: la).year().month().day().time(includingFractionalSeconds: false)
        return "\(start.formatted(style)) to \(end.formatted(style)) \(title ?? "")"
    }
}

@Suite(.enabled(if: hasSession), .serialized)
struct SeriesChangesTests {
    let google: Google

    init() async throws {
        google = try await Google()
    }

    @Test(arguments: cases) func theAppShowsWhatGoogleShows(_ item: SeriesCase) async throws {
        try await google.scoped { made in
            let phone = try await phone(for: item, made)
            for (index, change) in item.changes.enumerated() {
                let (write, planned) = try await phone.write(change)
                for id in await phone.ids() { await made.add(id) }
                try await google.moneta.events.send(write)
                let expected = try await phone.onGoogle()
                let atOnce = await phone.lines(planned)
                #expect(atOnce == expected, "at once after change \(index + 1), Google \(expected), app \(atOnce)")
                try await phone.sync()
                #expect(await phone.lines(phone.loaded) == expected, "synced after change \(index + 1)")
            }
        }
    }

    @Test func aSeriesChangedElsewhereKeepsBothChanges() async throws {
        try await google.scoped { made in
            let phone = try await phone(for: SeriesCase(name: "elsewhere", changes: []), made)
            let id = try #require(await phone.ids().first)
            _ = try await google.editEvent(id + "_20310113T170000Z", in: testCalendar, edit { $0.start = local("2031-01-15 09:00") })
            _ = try await google.editEvent(id, in: testCalendar, scope: .all, edit { $0.location = "Room 9" })
            let (write, _) = try await phone.write(.edit("2031-01-06 09:00", .all) { $0.title = "Moneta repeat new" })
            try await google.moneta.events.send(write)
            try await phone.sync()
            let expected = try await phone.onGoogle()
            #expect(expected.count == 5)
            #expect(expected.allSatisfy { $0.hasSuffix("new") })
            #expect(expected.contains { $0.hasPrefix("2031-01-15") })
            #expect(await phone.lines(phone.loaded) == expected)
            #expect(try await google.moneta.events.event(id, in: testCalendar).location == "Room 9")
        }
    }

    @Test(arguments: [Scope.this, .following, .all]) func aChangeToASeriesDeletedElsewhereIsRefused(scope: Scope) async throws {
        try await google.scoped { made in
            let phone = try await phone(for: SeriesCase(name: "gone", changes: []), made)
            let id = try #require(await phone.ids().first)
            try await google.moneta.events.delete(id, in: testCalendar)
            let (write, _) = try await phone.write(.edit("2031-01-13 09:00", scope) { $0.title = "Moneta repeat new" })
            await rejects(410) { try await google.moneta.events.send(write) }
            try await phone.sync()
            #expect(await phone.lines(phone.loaded).isEmpty)
        }
    }

    private func phone(for item: SeriesCase, _ made: Made) async throws -> Phone {
        var edit = EventEdit()
        edit.id = UUID().uuidString.lowercased().replacing("-", with: "")
        edit.title = "Moneta repeat"
        edit.start = local(item.start)
        edit.end = local(item.end)
        edit.startZone = la
        edit.allDay = item.allDay ? true : nil
        edit.recurrence = [item.rule]
        let series = try await google.createEvent(in: testCalendar, edit)
        await made.add(series.id)
        let phone = Phone(google.moneta.events, series: series.id)
        try await phone.sync()
        #expect(await phone.lines(phone.loaded) == (try await phone.onGoogle()), "created")
        return phone
    }
}
