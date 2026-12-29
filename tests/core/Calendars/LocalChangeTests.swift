import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, ##"{"id":"work","summary":"Work","backgroundColor":"#9fe1e7","accessRole":"owner"}"##)
private let home = try! decode(CalendarListEntry.self, ##"{"id":"home","summary":"Home","backgroundColor":"#f691b2","accessRole":"writer"}"##)

private func ny(_ text: String) -> Date { at(text, newYork) }

private func stored(_ json: String) throws -> Event {
    var event = try decode(Event.self, json)
    event.calendar = "work"
    event.color = "#9fe1e7"
    return event
}

private func loaded(_ events: Event...) -> LoadedCalendars {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work, home]))
    loaded.add(.events(events, calendar: "work"))
    return loaded
}

private func saved(_ loaded: LoadedCalendars) async throws -> LoadedCalendars {
    let cache = EventCache(LocalDatabase())
    let entries = try await cache.keep([work, home], account: "a1")
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    for entry in entries {
        let items = try loaded.events.filter { $0.calendar == entry.id }.map { try JSONDecoder().decode([String: JSON].self, from: encoder.encode($0)) }
        _ = try await cache.save(items, in: entry, syncToken: nil, replacing: true)
    }
    return try await cache.read()
}

private func single() throws -> Event {
    try stored(#"{"id":"one","summary":"Lunch","start":\#(timed("2027-01-04 12:00")),"end":\#(timed("2027-01-04 13:00"))}"#)
}

private func daily() throws -> Event {
    try stored(#"{"id":"s","summary":"Standup","start":\#(timed("2027-01-04 09:00")),"end":\#(timed("2027-01-04 09:30")),"recurrence":["RRULE:FREQ=DAILY"]}"#)
}

private func starts(_ loaded: LoadedCalendars, _ from: String, _ to: String) -> [String] {
    let occurrences = Occurrences(loaded.events, zone: newYork)
    return occurrences.occurrences(in: DateInterval(start: ny(from), end: ny(to))).map { occurrence in
        let event = occurrences.event(occurrence)
        return "\(event.summary ?? "") \(occurrence.start.formatted(Date.ISO8601FormatStyle(timeZone: newYork).month().day().time(includingFractionalSeconds: false)))"
    }
}

private func occurrence(_ loaded: LoadedCalendars, on day: String) throws -> Event {
    let occurrences = Occurrences(loaded.events, zone: newYork)
    return occurrences.event(try #require(occurrences.occurrences(in: DateInterval(start: ny(day), duration: 86_400)).first))
}

private func edit(_ configure: (inout EventEdit) -> Void) -> EventEdit {
    var edit = EventEdit()
    configure(&edit)
    return edit
}

@Test func aCreatedEventAppearsWithItsCalendarColor() throws {
    var calendars = loaded()
    let change = try calendars.creating(edit { $0.id = "new"; $0.title = "Plan"; $0.start = ny("2027-01-05 10:00"); $0.end = ny("2027-01-05 11:15") }, in: "home", zone: newYork)
    calendars.apply(change)
    let made = try #require(calendars.events.first { $0.id == "new" })
    #expect(made.calendar == "home")
    #expect(made.color == "#f691b2")
    #expect(made.start.instant(in: newYork) == ny("2027-01-05 10:00"))
    #expect(made.end.instant(in: newYork) == ny("2027-01-05 11:15"))
}

@Test func aBlockedTodoKeepsItsTodoAfterCreatingAndMoving() throws {
    var calendars = loaded()
    let todo = Todo(title: "Plan")
    calendars.apply(try calendars.creating(edit { $0.id = "new"; $0.start = ny("2027-01-05 10:00"); $0.end = ny("2027-01-05 10:30"); $0.block(todo) }, in: "home", zone: newYork))
    let made = try #require(calendars.events.first { $0.id == "new" })
    #expect(made.todo == todo.id)
    #expect(made.summary == "Plan")
    #expect(!made.done)
    let moved = try calendars.editing(made, scope: .this, edit { $0.start = ny("2027-01-05 12:00"); $0.end = ny("2027-01-05 12:30") }, zone: newYork)
    #expect(moved.added.first?.todo == todo.id)
}

@Test func aCreatedAllDayEventCoversItsDay() throws {
    let change = try loaded().creating(edit { $0.id = "day"; $0.allDay = true; $0.start = ny("2027-01-05"); $0.end = ny("2027-01-06"); $0.startZone = newYork }, in: "work", zone: newYork)
    let made = try #require(change.added.first)
    #expect(made.start.isDay)
    #expect(made.start.instant(in: newYork) == ny("2027-01-05"))
    #expect(made.end.instant(in: newYork) == ny("2027-01-06"))
}

@Test func aMovedEventTakesItsNewTimeAndTitle() throws {
    var calendars = loaded(try single())
    let change = try calendars.editing(try single(), scope: .this, edit { $0.title = "Late lunch"; $0.start = ny("2027-01-05 14:00"); $0.end = ny("2027-01-05 15:30") }, zone: newYork)
    calendars.apply(change)
    #expect(starts(calendars, "2027-01-04", "2027-01-06") == ["Late lunch 01-05T14:00:00"])
}

@Test func aCalendarChangeMovesTheEventAndTakesTheNewColor() throws {
    var calendars = loaded(try single())
    calendars.apply(try calendars.editing(try single(), scope: .this, edit { $0.calendar = "home" }, zone: newYork))
    let moved = try #require(calendars.events.first)
    #expect(calendars.events.count == 1)
    #expect(moved.calendar == "home")
    #expect(moved.color == "#f691b2")
}

@Test func thisOccurrenceMovesAlone() throws {
    var calendars = loaded(try daily())
    let tuesday = try occurrence(calendars, on: "2027-01-05")
    let change = try calendars.editing(tuesday, scope: .this, edit { $0.start = ny("2027-01-05 11:00"); $0.end = ny("2027-01-05 11:30") }, zone: newYork)
    calendars.apply(change)
    #expect(starts(calendars, "2027-01-04", "2027-01-07") == ["Standup 01-04T09:00:00", "Standup 01-05T11:00:00", "Standup 01-06T09:00:00"])
}

@Test func allOccurrencesShiftByTheDraggedAmount() throws {
    var calendars = loaded(try daily())
    let tuesday = try occurrence(calendars, on: "2027-01-05")
    calendars.apply(try calendars.editing(tuesday, scope: .all, edit { $0.start = ny("2027-01-05 10:00"); $0.end = ny("2027-01-05 10:30") }, zone: newYork))
    #expect(starts(calendars, "2027-01-04", "2027-01-07") == ["Standup 01-04T10:00:00", "Standup 01-05T10:00:00", "Standup 01-06T10:00:00"])
}

@Test func followingOccurrencesSplitOffAndTheEarlierOnesStay() throws {
    var calendars = loaded(try daily())
    let wednesday = try occurrence(calendars, on: "2027-01-06")
    let change = try calendars.editing(wednesday, scope: .following, edit { $0.id = "next"; $0.title = "Sync"; $0.start = ny("2027-01-06 15:00"); $0.end = ny("2027-01-06 15:30") }, zone: newYork)
    calendars.apply(change)
    #expect(starts(calendars, "2027-01-04", "2027-01-08") == ["Standup 01-04T09:00:00", "Standup 01-05T09:00:00", "Sync 01-06T15:00:00", "Sync 01-07T15:00:00"])
    #expect(calendars.events.contains { $0.id == "next" })
}

@Test func deletingOneOccurrenceLeavesTheOthers() throws {
    var calendars = loaded(try daily())
    let change = try calendars.deleting(try occurrence(calendars, on: "2027-01-05"), scope: .this, zone: newYork)
    calendars.apply(change)
    #expect(starts(calendars, "2027-01-04", "2027-01-07") == ["Standup 01-04T09:00:00", "Standup 01-06T09:00:00"])
}

@Test func deletingFollowingEndsTheSeriesBeforeThatDay() throws {
    var calendars = loaded(try daily())
    calendars.apply(try calendars.deleting(try occurrence(calendars, on: "2027-01-06"), scope: .following, zone: newYork))
    #expect(starts(calendars, "2027-01-04", "2027-01-10") == ["Standup 01-04T09:00:00", "Standup 01-05T09:00:00"])
}

@Test func deletingAllRemovesTheSeriesAndItsExceptions() throws {
    var calendars = loaded(try daily())
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-05"), scope: .this, edit { $0.title = "Moved" }, zone: newYork))
    calendars.apply(try calendars.deleting(try occurrence(calendars, on: "2027-01-04"), scope: .all, zone: newYork))
    #expect(calendars.events.isEmpty)
}

private func withExceptions() throws -> LoadedCalendars {
    var calendars = loaded(try daily())
    calendars.apply(try calendars.deleting(try occurrence(calendars, on: "2027-01-07"), scope: .this, zone: newYork))
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-08"), scope: .this, edit { $0.title = "Demo" }, zone: newYork))
    return calendars
}

@Test func splittingKeepsDeletedSlotsGoneAndDropsLaterExceptions() throws {
    var calendars = try withExceptions()
    let wednesday = try occurrence(calendars, on: "2027-01-06")
    calendars.apply(try calendars.editing(wednesday, scope: .following, edit { $0.id = "next"; $0.start = ny("2027-01-06 15:00"); $0.end = ny("2027-01-06 15:30") }, zone: newYork))
    #expect(starts(calendars, "2027-01-06", "2027-01-09") == ["Standup 01-06T15:00:00", "Standup 01-08T15:00:00"])
}

@Test func movingAllKeepsDeletedSlotsGoneAndDoesNotDuplicateExceptions() throws {
    var calendars = try withExceptions()
    let monday = try occurrence(calendars, on: "2027-01-04")
    calendars.apply(try calendars.editing(monday, scope: .all, edit { $0.start = ny("2027-01-04 10:00"); $0.end = ny("2027-01-04 10:30") }, zone: newYork))
    #expect(starts(calendars, "2027-01-06", "2027-01-09") == ["Standup 01-06T10:00:00", "Standup 01-08T10:00:00"])
}

@Test func movingAllADayEarlierMovesTheDeletedSlotAndShowsTheDayItLeft() throws {
    var calendars = try withExceptions()
    let tuesday = try occurrence(calendars, on: "2027-01-05")
    calendars.apply(try calendars.editing(tuesday, scope: .all, edit { $0.start = ny("2027-01-04 09:00"); $0.end = ny("2027-01-04 09:30") }, zone: newYork))
    #expect(starts(calendars, "2027-01-05", "2027-01-09") == ["Standup 01-05T09:00:00", "Standup 01-07T09:00:00", "Demo 01-08T09:00:00"])
}

@Test func renamingAllKeepsItsExceptions() throws {
    var calendars = try withExceptions()
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-04"), scope: .all, edit { $0.title = "Sync" }, zone: newYork))
    #expect(starts(calendars, "2027-01-06", "2027-01-09") == ["Sync 01-06T09:00:00", "Demo 01-08T09:00:00"])
}

@Test func renamingAllAlsoRenamesAMovedOccurrenceThatKeptItsTitle() throws {
    var calendars = loaded(try daily())
    let second = try occurrence(calendars, on: "2027-01-05")
    calendars.apply(try calendars.editing(second, scope: .this, edit { $0.start = ny("2027-01-06 11:00"); $0.location = "Room 9" }, zone: newYork))
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-04"), scope: .all, edit { $0.title = "Sync"; $0.location = "Hall" }, zone: newYork))
    #expect(starts(calendars, "2027-01-04", "2027-01-07") == ["Sync 01-04T09:00:00", "Sync 01-06T09:00:00", "Sync 01-06T11:00:00"])
    #expect(calendars.events.compactMap(\.location).sorted() == ["Hall", "Room 9"])
}

private func weeklyWithChanges() throws -> LoadedCalendars {
    var calendars = loaded(try stored(#"{"id":"s","summary":"Review","start":\#(timed("2027-01-04 09:00")),"end":\#(timed("2027-01-04 10:00")),"recurrence":["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5"]}"#))
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-11"), scope: .this, edit { $0.start = ny("2027-01-19 11:00") }, zone: newYork))
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-18"), scope: .this, edit { $0.title = "Demo" }, zone: newYork))
    calendars.apply(try calendars.deleting(try occurrence(calendars, on: "2027-01-25"), scope: .this, zone: newYork))
    return calendars
}

@Test(arguments: [
    (edit { $0.recurrence = ["RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=5;BYDAY=MO"] }, [
        "Review 01-04T09:00:00", "Demo 01-18T09:00:00", "Review 02-01T09:00:00", "Review 02-15T09:00:00", "Review 03-01T09:00:00",
    ]),
    (edit { $0.recurrence = [] }, ["Review 01-04T09:00:00"]),
    (edit { $0.ends = .after(2) }, ["Review 01-04T09:00:00", "Review 01-19T11:00:00"]),
    (edit { $0.ends = .on(DateComponents(year: 2027, month: 1, day: 6)) }, ["Review 01-04T09:00:00"]),
    (edit { $0.startZone = TimeZone(identifier: "Europe/London"); $0.endZone = $0.startZone }, [
        "Review 01-04T09:00:00", "Review 01-11T09:00:00", "Demo 01-18T09:00:00", "Review 02-01T09:00:00",
    ]),
    (edit { $0.start = ny("2027-01-04 10:00") }, [
        "Review 01-04T10:00:00", "Review 01-11T10:00:00", "Review 01-18T10:00:00", "Review 02-01T10:00:00",
    ]),
])
func changingAllKeepsOnlyTheChangedOccurrencesThatStillHaveASlot(change: EventEdit, expected: [String]) throws {
    var calendars = try weeklyWithChanges()
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-04"), scope: .all, change, zone: newYork))
    #expect(starts(calendars, "2027-01-01", "2027-04-01") == expected)
}

@Test func lengtheningAllAlsoSetsTheLengthOfChangedOccurrences() throws {
    var calendars = try weeklyWithChanges()
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-02-01"), scope: .this, edit { $0.end = ny("2027-02-01 11:00") }, zone: newYork))
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-04"), scope: .all, edit { $0.end = ny("2027-01-04 10:30") }, zone: newYork))
    let shown = Occurrences(calendars.events, zone: newYork).occurrences(in: DateInterval(start: ny("2027-01-01 00:00"), end: ny("2027-04-01 00:00")))
    #expect(shown.map { $0.end.timeIntervalSince($0.start) } == [5400, 5400, 5400, 5400])
    #expect(starts(calendars, "2027-01-19", "2027-01-20") == ["Review 01-19T11:00:00"])
}

@Test func movingAllToAnotherCalendarLeavesNoExceptionsBehind() throws {
    var calendars = try withExceptions()
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-04"), scope: .all, edit { $0.calendar = "home" }, zone: newYork))
    #expect(calendars.events.allSatisfy { $0.calendar == "home" })
}

@Test(arguments: [(3, 1, ["03-14", "03-15", "03-16"]), (2, 2, ["03-14", "03-16"])])
func aNewRepeatFromTheDayTheClockSkipsStartsOnThatDay(count: Int, every: Int, days: [String]) throws {
    var calendars = loaded(try stored(#"{"id":"s","summary":"Backup","start":\#(timed("2027-03-12 02:30")),"end":\#(timed("2027-03-12 03:00")),"recurrence":["RRULE:FREQ=DAILY;COUNT=6"]}"#))
    let sunday = try occurrence(calendars, on: "2027-03-14")
    calendars.apply(try calendars.editing(sunday, scope: .following, edit { $0.id = "next"; $0.recurrence = ["RRULE:FREQ=DAILY;INTERVAL=\(every);COUNT=\(count)"] }, zone: newYork))
    #expect(starts(calendars, "2027-03-14", "2027-04-01") == days.map { "Backup \($0)T03:30:00" })
}

@Test func aSplitWithoutANewIdIsRefused() throws {
    let calendars = loaded(try daily())
    #expect(throws: HTTPError.self) {
        try calendars.editing(try occurrence(calendars, on: "2027-01-06"), scope: .following, edit { $0.title = "Sync" }, zone: newYork)
    }
}

@Test(arguments: ["WEEKLY;BYDAY=MO", "MONTHLY;BYMONTHDAY=4"], ["COUNT=3", "UNTIL=20270307T045959Z"])
func segmentScopesAndMoves(pattern: String, bound: String) async throws {
    let weekly = pattern.hasPrefix("WEEKLY")
    var series = try daily()
    let limit = weekly ? bound.replacing("20270307", with: "20270121") : bound
    series.recurrence = ["RRULE:FREQ=\(pattern);\(limit)"]
    var calendars = loaded(series)
    let days = weekly ? ["01-04", "01-11", "01-18"] : ["01-04", "02-04", "03-04"]
    let moved = weekly ? ["01-05", "01-12", "01-19"] : ["01-05", "02-05", "03-05"]
    func times(_ dates: [String], hour: String = "09") -> [String] {
        dates.map { "Standup \($0)T\(hour):00:00" }
    }
    func visible() -> [String] { starts(calendars, "2027-01-01", "2027-05-01") }
    #expect(visible() == times(days))
    for i in days.indices {
        let event = try occurrence(calendars, on: "2027-" + days[i])
        let date = edit { $0.start = ny("2027-" + moved[i] + " 09:00") }
        let time = edit { $0.start = ny("2027-" + days[i] + " 10:00") }
        let standard: [Scope] = i == 0 ? [.this, .all] : [.this, .following, .all]
        #expect(calendars.scopes(for: event, edit: date, zone: newYork) == [.this, i == 0 ? .all : .following])
        #expect(calendars.scopes(for: event, edit: time, zone: newYork) == standard)
        #expect(calendars.scopes(for: event, edit: nil, zone: newYork) == standard)
        #expect(calendars.scopes(for: event, edit: edit { $0.visibility = .private }, zone: newYork) == standard.filter { $0 != .this })
    }
    let head = try occurrence(calendars, on: "2027-" + days[0])
    let shift = edit { $0.start = ny("2027-" + moved[0] + " 09:00") }
    calendars.apply(try calendars.editing(head, scope: .all, shift, zone: newYork))
    calendars = try await saved(calendars)
    #expect(visible() == times(moved))
    let shifted = weekly ? "WEEKLY;BYDAY=TU" : "MONTHLY;BYMONTHDAY=5"
    #expect(calendars.events.first?.recurrence == ["RRULE:FREQ=\(shifted);\(limit)"])
    calendars = loaded(series)
    let final = try occurrence(calendars, on: "2027-" + days[2])
    let beyond = weekly ? "01-21" : "03-07"
    let tail = edit { $0.id = "final"; $0.start = ny("2027-" + beyond + " 09:00") }
    calendars.apply(try calendars.editing(final, scope: .following, tail, zone: newYork))
    calendars = try await saved(calendars)
    #expect(visible() == times([days[0], days[1], beyond]))
    let end = bound == "COUNT=3" ? "COUNT=1" : (weekly ? "UNTIL=20270121T140000Z" : "UNTIL=20270307T140000Z")
    let frequency = weekly ? "WEEKLY" : "MONTHLY"
    let selector = weekly ? "BYDAY=TH" : "BYMONTHDAY=7"
    #expect(calendars.events.first { $0.id == "final" }?.recurrence == ["RRULE:FREQ=\(frequency);\(end);\(selector)"])
    let originalSelector = weekly ? "BYDAY=MO" : "BYMONTHDAY=4"
    #expect(calendars.events.first { $0.id == series.id }?.recurrence == ["RRULE:FREQ=\(frequency);COUNT=2;\(originalSelector)"])
    calendars = loaded(series)
    let middle = try occurrence(calendars, on: "2027-" + days[1])
    let move = edit { $0.start = ny("2027-" + moved[1] + " 09:00") }
    calendars.apply(try calendars.editing(middle, scope: .this, move, zone: newYork))
    #expect(visible() == times([days[0], moved[1], days[2]]))
    let last = try occurrence(calendars, on: "2027-" + days[2])
    let later = edit { $0.start = ny("2027-" + days[2] + " 10:00") }
    calendars.apply(try calendars.editing(last, scope: .all, later, zone: newYork))
    #expect(visible() == times(days, hour: "10"))
    calendars = loaded(series)
    var split = move
    split.id = "tail"
    calendars.apply(try calendars.editing(middle, scope: .following, split, zone: newYork))
    calendars = try await saved(calendars)
    #expect(visible() == times([days[0], moved[1], moved[2]]))
    let first = try occurrence(calendars, on: "2027-" + moved[1])
    let back = edit { $0.start = ny("2027-" + days[1] + " 09:00") }
    #expect(calendars.scopes(for: first, edit: back, zone: newYork) == [.this, .all])
    calendars.apply(try calendars.editing(first, scope: .all, back, zone: newYork))
    #expect(visible() == times(days))
}

@Test func detachedOccurrenceUsesOriginalSlotForPositionAndDisplayedDateForMoves() throws {
    var calendars = loaded(try daily())
    let second = try occurrence(calendars, on: "2027-01-05")
    let earlier = edit { $0.start = ny("2027-01-03 09:00") }
    calendars.apply(try calendars.editing(second, scope: .this, earlier, zone: newYork))
    let detached = try occurrence(calendars, on: "2027-01-03")
    let time = edit { $0.start = ny("2027-01-03 10:00") }
    let date = edit { $0.start = ny("2027-01-05 10:00") }
    #expect(calendars.scopes(for: detached, edit: time, zone: newYork) == [.this, .following, .all])
    #expect(calendars.scopes(for: detached, edit: date, zone: newYork) == [.this, .following])
    let rule = edit { $0.recurrence = ["RRULE:FREQ=WEEKLY"] }
    #expect(calendars.scopes(for: detached, edit: rule, zone: newYork) == [.following, .all])
    let first = try occurrence(calendars, on: "2027-01-04")
    #expect(calendars.scopes(for: first, edit: rule, zone: newYork) == [.all])
}

@Test func timeOnlyAllOnDetachedDayUsesOriginalSeriesDates() throws {
    var series = try daily()
    series.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=3"]
    var calendars = loaded(series)
    let second = try occurrence(calendars, on: "2027-01-11")
    let move = edit { $0.start = ny("2027-01-13 12:00") }
    calendars.apply(try calendars.editing(second, scope: .this, move, zone: newYork))
    let detached = try occurrence(calendars, on: "2027-01-13")
    let time = edit { $0.start = ny("2027-01-13 14:00"); $0.end = ny("2027-01-13 14:45") }
    calendars.apply(try calendars.editing(detached, scope: .all, time, zone: newYork))
    #expect(starts(calendars, "2027-01-01", "2027-02-01") == ["Standup 01-04T14:00:00", "Standup 01-11T14:00:00", "Standup 01-18T14:00:00"])
    #expect(calendars.events.first?.end.instant(in: newYork) == ny("2027-01-04 14:45"))
}

@Test func draggedOccurrenceSurvivesReorderingAndIgnoresRemovedEvents() throws {
    let master = try daily()
    var other = master
    other.calendar = "home"
    let original = Occurrences([other, master], zone: newYork)
    let day = DateInterval(start: ny("2027-01-11"), duration: 86_400)
    let drag = try #require(original.occurrences(in: day).first { $0.item == 1 })
    let reordered = Occurrences([master, other], zone: newYork)
    let resolved = reordered.event(drag, id: master.id, calendar: "work")
    #expect(resolved?.calendar == "work")
    #expect(resolved?.id == original.event(drag).id)
    let removed = Occurrences([other], zone: newYork)
    #expect(removed.event(drag, id: master.id, calendar: "work") == nil)
}

@Test func detachedTimeEditKeepsTheSeriesDayAcrossMidnight() throws {
    var series = try daily()
    series.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=3"]
    var calendars = loaded(series)
    let monday = try occurrence(calendars, on: "2027-01-11")
    let move = edit { $0.start = at("2027-01-13 17:00", losAngeles) }
    calendars.apply(try calendars.editing(monday, scope: .this, move, zone: losAngeles))
    let detached = try occurrence(calendars, on: "2027-01-13")
    let time = edit { $0.start = at("2027-01-13 22:00", losAngeles); $0.end = at("2027-01-13 22:45", losAngeles) }
    #expect(calendars.scopes(for: detached, edit: time, zone: losAngeles).contains(.all))
    calendars.apply(try calendars.editing(detached, scope: .all, time, zone: losAngeles))
    let range = DateInterval(start: ny("2027-01-01"), end: ny("2027-02-01"))
    let slots = Occurrences(calendars.events, zone: losAngeles).occurrences(in: range)
    #expect(slots.map(\.start) == ["04", "11", "18"].map { ny("2027-01-\($0) 01:00") })
    #expect(slots.first?.end == ny("2027-01-04 01:45"))
    var remote = time
    remote.displayZone = losAngeles
    let patch = RepeatingEvents.seriesEdit(remote, dragged: detached, onto: series, in: newYork)
    #expect(patch.start == slots.first?.start)
    #expect(patch.end == slots.first?.end)
}

@Test func aRefreshCanRemoveTheDraggedSlotWithoutRemovingItsMaster() throws {
    var master = try daily()
    let original = Occurrences([master], zone: newYork)
    let drag = try #require(original.occurrences(in: DateInterval(start: ny("2027-01-11"), duration: 86400)).first)
    var cancelled = original.event(drag)
    cancelled.status = "cancelled"
    #expect(Occurrences([master, cancelled], zone: newYork).event(drag, id: master.id, calendar: "work") == nil)
    master.recurrence = ["RRULE:FREQ=DAILY", "EXDATE:20270111T140000Z"]
    #expect(Occurrences([master], zone: newYork).event(drag, id: master.id, calendar: "work") == nil)
    master.recurrence = ["RRULE:FREQ=DAILY;COUNT=2"]
    #expect(Occurrences([master], zone: newYork).event(drag, id: master.id, calendar: "work") == nil)
}

@Test func anImmediateTailEditDependsOnThePendingSplit() throws {
    var calendars = loaded(try daily(), try single())
    let split = try calendars.editing(occurrence(calendars, on: "2027-01-06"), scope: .following,
        edit { $0.id = "tail"; $0.title = "Planning" }, zone: newYork)
    calendars.apply(split)
    let tail = try occurrence(calendars, on: "2027-01-07")
    let rename = edit { $0.title = "Renamed" }
    let instance = try calendars.editing(tail, scope: .this, rename, zone: newYork)
    let segment = try calendars.editing(tail, scope: .all, rename, zone: newYork)
    let unrelated = try calendars.editing(single(), scope: .this, rename, zone: newYork)
    #expect(instance.overlaps(split))
    #expect(segment.overlaps(split))
    #expect(!unrelated.overlaps(split))
}

@Test func aRenameSplitInheritsTheDetachedDayClockAndDuration() throws {
    var series = try daily()
    series.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4"]
    var calendars = loaded(series)
    let monday = try occurrence(calendars, on: "2027-01-11")
    let move = edit { $0.start = ny("2027-01-13 15:00"); $0.end = ny("2027-01-13 15:45") }
    calendars.apply(try calendars.editing(monday, scope: .this, move, zone: newYork))
    let detached = try occurrence(calendars, on: "2027-01-13")
    let rename = edit { $0.id = "tail"; $0.title = "Planning" }
    calendars.apply(try calendars.editing(detached, scope: .following, rename, zone: newYork))
    #expect(starts(calendars, "2027-01-01", "2027-02-01") == [
        "Standup 01-04T09:00:00", "Planning 01-13T15:00:00", "Planning 01-20T15:00:00", "Planning 01-27T15:00:00",
    ])
    let next = try occurrence(calendars, on: "2027-01-20")
    #expect(next.id == "tail_20270120T200000Z")
    #expect(next.end.instant(in: newYork) == ny("2027-01-20 15:45"))
}

@Test(arguments: ["04", "05"])
func anEarlierClockDoesNotReopenASplitSegment(firstDay: String) throws {
    var series = try daily()
    series.start = .moment(ny("2027-01-\(firstDay) 09:00"), zone: newYork.identifier)
    series.end = .moment(ny("2027-01-\(firstDay) 09:30"), zone: newYork.identifier)
    series.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270119T045959Z"]
    var calendars = loaded(series)
    let second = try occurrence(calendars, on: "2027-01-11")
    let split = edit { $0.id = "tail"; $0.title = "Planning" }
    calendars.apply(try calendars.editing(second, scope: .following, split, zone: newYork))
    let first = try occurrence(calendars, on: "2027-01-\(firstDay)")
    let earlier = edit { $0.start = ny("2027-01-\(firstDay) 08:00") }
    calendars.apply(try calendars.editing(first, scope: .all, earlier, zone: newYork))
    #expect(starts(calendars, "2027-01-01", "2027-02-01") == [
        "Standup 01-\(firstDay)T08:00:00", "Planning 01-11T09:00:00", "Planning 01-18T09:00:00",
    ])
}

@Test func aLateDisplayClockKeepsMonthlyDatesAcrossSeriesMidnight() throws {
    var series = try daily()
    series.start = .moment(ny("2027-01-31 09:00"), zone: newYork.identifier)
    series.end = .moment(ny("2027-01-31 09:30"), zone: newYork.identifier)
    series.recurrence = ["RRULE:FREQ=MONTHLY;BYMONTHDAY=31;COUNT=3"]
    var calendars = loaded(series)
    let march = try occurrence(calendars, on: "2027-03-31")
    let time = edit { $0.displayZone = losAngeles; $0.start = at("2027-03-31 22:00", losAngeles) }
    calendars.apply(try calendars.editing(march, scope: .all, time, zone: losAngeles))
    let range = DateInterval(start: ny("2027-01-01"), end: ny("2027-07-01"))
    let slots = Occurrences(calendars.events, zone: losAngeles).occurrences(in: range)
    #expect(slots.map(\.start) == ["01", "03", "05"].map { ny("2027-\($0)-31 01:00") })
    #expect(calendars.events.first?.recurrence == series.recurrence)
}

@Test func replacingAnIntervalPreservesExistingExcludedDates() throws {
    var series = try daily()
    series.recurrence = ["RRULE:FREQ=DAILY", "EXDATE:20270118T140000Z"]
    var calendars = loaded(series)
    let first = try occurrence(calendars, on: "2027-01-04")
    let interval = edit { $0.recurrence = ["RRULE:FREQ=WEEKLY;INTERVAL=2"] }
    calendars.apply(try calendars.editing(first, scope: .all, interval, zone: newYork))
    #expect(starts(calendars, "2027-01-01", "2027-02-05") == ["Standup 01-04T09:00:00", "Standup 02-01T09:00:00"])
}

@Test(arguments: ["RRULE:FREQ=MONTHLY;BYMONTHDAY=1;COUNT=3", "RRULE:FREQ=MONTHLY;COUNT=3"])
func aTimeOnlyEditPreservesTheFirstInTheSeriesZone(rule: String) throws {
    var series = try daily()
    series.start = .moment(ny("2027-01-01 01:00"), zone: newYork.identifier)
    series.end = .moment(ny("2027-01-01 01:30"), zone: newYork.identifier)
    series.recurrence = [rule]
    var calendars = loaded(series)
    let range = DateInterval(start: ny("2026-12-01"), end: ny("2027-04-01"))
    let original = Occurrences(calendars.events, zone: losAngeles)
    let slots = original.occurrences(in: range)
    let days = ["2026-12-31", "2027-01-31", "2027-02-28"]
    #expect(slots.map(\.start) == days.map { at($0 + " 22:00", losAngeles) })
    let last = original.event(try #require(slots.last))
    let noon = edit { $0.displayZone = losAngeles; $0.start = at("2027-02-28 12:00", losAngeles) }
    calendars.apply(try calendars.editing(last, scope: .all, noon, zone: losAngeles))
    let moved = Occurrences(calendars.events, zone: losAngeles).occurrences(in: range)
    #expect(moved.map(\.start) == ["01", "02", "03"].map { ny("2027-\($0)-01 15:00") })
}

@Test func anAllDaySplitRetainsItsCountWhenMovedEarlier() throws {
    let series = try stored(#"{"id":"s","summary":"Day","start":{"date":"2027-01-04"},"end":{"date":"2027-01-05"},"recurrence":["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4"]}"#)
    var calendars = loaded(series)
    let third = try occurrence(calendars, on: "2027-01-18")
    calendars.apply(try calendars.editing(third, scope: .following, edit { $0.id = "tail" }, zone: newYork))
    let first = try occurrence(calendars, on: "2027-01-04")
    calendars.apply(try calendars.editing(first, scope: .all, edit { $0.start = ny("2027-01-03") }, zone: newYork))
    #expect(starts(calendars, "2027-01-01", "2027-02-01") == [
        "Day 01-03T00:00:00", "Day 01-10T00:00:00", "Day 01-18T00:00:00", "Day 01-25T00:00:00",
    ])
}

@Test func aRenameSplitCopiesTheMovedExceptionToTheNewSegment() async throws {
    var series = try daily()
    series.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4"]
    var calendars = loaded(series)
    let third = try occurrence(calendars, on: "2027-01-18")
    let move = edit { $0.start = ny("2027-01-20 13:00"); $0.end = ny("2027-01-20 14:00"); $0.location = "Office"; $0.title = "Special" }
    calendars.apply(try calendars.editing(third, scope: .this, move, zone: newYork))
    let second = try occurrence(calendars, on: "2027-01-11")
    let rename = edit { $0.id = "tail"; $0.title = "Planning" }
    calendars.apply(try calendars.editing(second, scope: .following, rename, zone: newYork))
    calendars = try await saved(calendars)
    #expect(starts(calendars, "2027-01-11", "2027-02-01") == [
        "Planning 01-11T09:00:00", "Planning 01-20T13:00:00", "Planning 01-25T09:00:00",
    ])
    let copy = try occurrence(calendars, on: "2027-01-20")
    #expect(copy.id == "tail_20270118T140000Z")
    #expect(copy.recurringEventId == "tail")
    #expect(copy.location == "Office")
    #expect(copy.end.instant(in: newYork) == ny("2027-01-20 14:00"))
    calendars.apply(try calendars.deleting(copy, scope: .this, zone: newYork))
    #expect(starts(calendars, "2027-01-11", "2027-02-01") == ["Planning 01-11T09:00:00", "Planning 01-25T09:00:00"])
}

@Test func aClockChangePreservesTheFinalSlotAtAnInclusiveUntil() throws {
    var series = try daily()
    series.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270118T140000Z"]
    var calendars = loaded(series)
    let middle = try occurrence(calendars, on: "2027-01-11")
    calendars.apply(try calendars.editing(middle, scope: .all, edit { $0.start = ny("2027-01-11 10:00") }, zone: newYork))
    #expect(starts(calendars, "2027-01-01", "2027-02-01") == [
        "Standup 01-04T10:00:00", "Standup 01-11T10:00:00", "Standup 01-18T10:00:00",
    ])
}

@Test(arguments: [Scope.all, .following], [losAngeles, TimeZone.gmt])
func clockEditsKeepTheSeriesMonthDays(scope: Scope, display: TimeZone) throws {
    for rule in ["RRULE:FREQ=MONTHLY;BYMONTHDAY=31;COUNT=5", "RRULE:FREQ=MONTHLY;COUNT=5", "RRULE:FREQ=MONTHLY;BYMONTHDAY=31;UNTIL=20270901T010000Z"] {
        let west = display == losAngeles
        let hour = west ? "01" : "21"
        var series = try daily()
        series.start = .moment(ny("2027-01-31 " + hour + ":00"), zone: newYork.identifier)
        series.end = .moment(ny("2027-01-31 " + hour + ":30"), zone: newYork.identifier)
        series.recurrence = [rule]
        var calendars = loaded(series)
        let range = DateInterval(start: ny("2027-01-01"), end: ny("2027-10-01"))
        let source = Occurrences(calendars.events, zone: display)
        let march = source.event(try #require(source.occurrences(in: range).dropFirst().first))
        let noon = edit { $0.id = "tail"; $0.displayZone = display; $0.start = at(west ? "2027-03-30 12:00" : "2027-04-01 12:00", display) }
        calendars.apply(try calendars.editing(march, scope: scope, noon, zone: display))
        let moved = Occurrences(calendars.events, zone: display).occurrences(in: range)
        let expected = ["01", "03", "05", "07", "08"].map { month in
            let clock = scope == .following && month == "01" ? hour : (west ? "15" : "08")
            return ny("2027-\(month)-31 \(clock):00")
        }
        #expect(moved.map(\.start) == expected)
        #expect(calendars.events.allSatisfy { $0.start.zone == newYork })
    }
}

@Test func splitDetailsSurviveTheOptimisticCacheRoundTrip() async throws {
    var calendars = loaded(try daily())
    let second = try occurrence(calendars, on: "2027-01-05")
    let details = edit {
        $0.id = "tail"
        $0.colorId = "7"
        $0.visibility = .private
        $0.availability = .free
        $0.reminders = Event.Reminders(useDefault: false, overrides: [Reminder(argument: "popup:15")!])
        $0.guests = ["guest@example.invalid"]
    }
    calendars.apply(try calendars.editing(second, scope: .following, details, zone: newYork))
    calendars = try await saved(calendars)
    let next = try occurrence(calendars, on: "2027-01-06")
    #expect(next.colorId == "7")
    #expect(next.visibility == .private)
    #expect(next.transparency == .free)
    #expect(next.reminders?.overrides?.first?.minutes == 15)
    #expect(next.attendees?.first?.email == "guest@example.invalid")
    #expect(try occurrence(calendars, on: "2027-01-04").colorId == nil)
}

@Test func aSplitInheritsDetachedDetailsBeforeApplyingTheNewEdit() throws {
    var calendars = loaded(try daily())
    let second = try occurrence(calendars, on: "2027-01-05")
    let rename = edit { $0.title = "Team sync"; $0.location = "Office"; $0.description = "Bring notes" }
    calendars.apply(try calendars.editing(second, scope: .this, rename, zone: newYork))
    let detached = try occurrence(calendars, on: "2027-01-05")
    let later = edit { $0.id = "tail"; $0.start = ny("2027-01-05 11:00"); $0.location = "Library" }
    calendars.apply(try calendars.editing(detached, scope: .following, later, zone: newYork))
    let next = try occurrence(calendars, on: "2027-01-06")
    #expect(next.summary == "Team sync")
    #expect(next.description == "Bring notes")
    #expect(next.location == "Library")
    #expect(next.start.instant(in: newYork) == ny("2027-01-06 11:00"))
}

@Test func anEndOnlySplitResizesLaterExceptionsWithoutMovingThem() throws {
    var calendars = loaded(try daily())
    let third = try occurrence(calendars, on: "2027-01-06")
    calendars.apply(try calendars.editing(third, scope: .this, edit { $0.start = ny("2027-01-08 13:00") }, zone: newYork))
    let second = try occurrence(calendars, on: "2027-01-05")
    var resize = EventEdit()
    resize.id = "tail"
    let start = ny("2027-01-05 09:00")
    resize.setTimes(start: start, end: ny("2027-01-05 10:15"), allDay: false, from: (start, ny("2027-01-05 09:30"), false), zone: newYork)
    #expect(resize.start == nil && resize.allDay == nil && resize.startZone == nil)
    calendars.apply(try calendars.editing(second, scope: .following, resize, zone: newYork))
    let moved = try #require(calendars.events.first { $0.recurringEventId == "tail" })
    #expect(moved.start.instant(in: newYork) == ny("2027-01-08 13:00"))
    #expect(moved.end.instant(in: newYork) == ny("2027-01-08 14:15"))
}

@Test(arguments: [losAngeles, kolkata]) func resizingAnAllDayEventKeepsItsDaysWhenThePhoneAndAccountZonesDiffer(phone: TimeZone) throws {
    let event = try stored(#"{"id":"trip","start":{"date":"2027-01-05"},"end":{"date":"2027-01-06"}}"#)
    let start = at("2027-01-05", phone)
    var resize = EventEdit()
    resize.setTimes(start: start, end: at("2027-01-07", phone), allDay: true, from: (start, at("2027-01-06", phone), true), zone: phone)
    let times = try resize.times(current: event, userZone: newYork, defaultLength: 60)
    #expect(times.start.wire["date"]?.string == "2027-01-05")
    #expect(times.end.wire["date"]?.string == "2027-01-07")
}

@Test(arguments: [losAngeles, kolkata]) func resizingAnAllDaySeriesKeepsItsDaysWhenThePhoneAndAccountZonesDiffer(phone: TimeZone) throws {
    let series = try stored(#"{"id":"s","start":{"date":"2027-01-04"},"end":{"date":"2027-01-05"},"recurrence":["RRULE:FREQ=WEEKLY"]}"#)
    let dragged = try stored(#"{"id":"s_1","recurringEventId":"s","start":{"date":"2027-01-11"},"end":{"date":"2027-01-12"},"originalStartTime":{"date":"2027-01-11"}}"#)
    let start = at("2027-01-11", phone)
    var resize = EventEdit()
    resize.setTimes(start: start, end: at("2027-01-13", phone), allDay: true, from: (start, at("2027-01-12", phone), true), zone: phone)
    let changes = RepeatingEvents.seriesEdit(resize, dragged: dragged, onto: series, in: newYork)
    #expect(changes.start == nil && changes.startZone == nil)
    let times = try changes.times(current: series, userZone: newYork, defaultLength: 60)
    #expect(times.start.wire["date"]?.string == "2027-01-04")
    #expect(times.end.wire["date"]?.string == "2027-01-06")
}

private let guests = #""organizer":{"email":"jo@example.com"},"attendees":[{"email":"jo@example.com","responseStatus":"accepted"},{"email":"me@example.com","self":true,"responseStatus":"needsAction"}]"#

private func invite() throws -> Event {
    try stored(#"{"id":"one","start":\#(timed("2027-01-04 12:00")),"end":\#(timed("2027-01-04 13:00")),\#(guests)}"#)
}

private func dailyInvite() throws -> Event {
    try stored(#"{"id":"s","start":\#(timed("2027-01-04 09:00")),"end":\#(timed("2027-01-04 09:30")),"recurrence":["RRULE:FREQ=DAILY"],\#(guests)}"#)
}

private func answers(_ loaded: LoadedCalendars) throws -> [Event.Response?] {
    try ["2027-01-04", "2027-01-05", "2027-01-06"].map { try occurrence(loaded, on: $0).myAnswer }
}

@Test func onlyAnEventSomeoneElseOrganizesWithYouAsAGuestIsAnInvite() throws {
    #expect(try invite().invited)
    #expect(try !single().invited)
    let mine = try stored(#"{"id":"mine","start":{"date":"2027-01-04"},"end":{"date":"2027-01-05"},"organizer":{"email":"me@example.com","self":true},"attendees":[{"email":"me@example.com","self":true}]}"#)
    #expect(!mine.invited)
}

@Test(arguments: [Event.Response.accepted, .declined, .tentative])
func anAnswerShowsAtOnceAndLeavesOtherGuestsAlone(response: Event.Response) throws {
    let event = try invite()
    var calendars = loaded(event)
    let change = try calendars.answering(event, scope: .this, response)
    calendars.apply(change)
    #expect(calendars.latest(event).myAnswer == response)
    #expect(calendars.latest(event).attendees?.first?.responseStatus == .accepted)
}

@Test func answeringOneOccurrenceLeavesTheOthersWaiting() throws {
    var calendars = loaded(try dailyInvite())
    let tuesday = try occurrence(calendars, on: "2027-01-05")
    let change = try calendars.answering(tuesday, scope: .this, .accepted)
    calendars.apply(change)
    #expect(try answers(calendars) == [.needsAction, .accepted, .needsAction])
}

@Test func answeringEveryOccurrenceReplacesEarlierSingleAnswers() throws {
    var calendars = loaded(try dailyInvite())
    let tuesday = try occurrence(calendars, on: "2027-01-05")
    calendars.apply(try calendars.answering(tuesday, scope: .this, .declined))
    calendars.apply(try calendars.answering(tuesday, scope: .all, .accepted))
    #expect(try answers(calendars) == [.accepted, .accepted, .accepted])
}

@Test func anAnswerCannotStartPartWayThroughASeries() throws {
    let calendars = loaded(try dailyInvite())
    let tuesday = try occurrence(calendars, on: "2027-01-05")
    #expect(throws: HTTPError.self) { try calendars.answering(tuesday, scope: .following, .accepted) }
}

@Test func anAnswerFromAStaleCardKeepsTheNewTime() throws {
    let stale = try invite()
    var calendars = loaded(stale)
    calendars.apply(try calendars.editing(stale, scope: .this, edit { $0.start = ny("2027-01-04 16:00"); $0.end = ny("2027-01-04 17:00") }, zone: newYork))
    calendars.apply(try calendars.answering(stale, scope: .this, .accepted))
    #expect(starts(calendars, "2027-01-04", "2027-01-05") == [" 01-04T16:00:00"])
    #expect(calendars.latest(stale).myAnswer == .accepted)
}

@Test func aNoteIsSentWithTheSameAnswer() throws {
    let event = try invite()
    var calendars = loaded(event)
    calendars.apply(try calendars.answering(event, scope: .this, .accepted))
    calendars.apply(try calendars.answering(event, scope: .this, .accepted, comment: "Running late"))
    #expect(calendars.latest(event).myNote == "Running late")
    #expect(calendars.latest(event).myAnswer == .accepted)
    #expect(calendars.latest(event).attendees?.first?.comment == nil)
}

@Test func aNewAnswerKeepsTheNoteUntilItIsCleared() throws {
    let event = try invite()
    var calendars = loaded(event)
    calendars.apply(try calendars.answering(event, scope: .this, .accepted, comment: "Running late"))
    calendars.apply(try calendars.answering(event, scope: .this, .declined))
    #expect(calendars.latest(event).myNote == "Running late")
    calendars.apply(try calendars.answering(event, scope: .this, .declined, comment: ""))
    #expect(calendars.latest(event).myNote.isEmpty)
}

@Test(arguments: [(Scope.this, ["", "Away", ""]), (.all, ["Away", "Away", "Away"])])
func aNoteFollowsTheScopeOfTheAnswer(scope: Scope, notes: [String]) throws {
    var calendars = loaded(try dailyInvite())
    let tuesday = try occurrence(calendars, on: "2027-01-05")
    calendars.apply(try calendars.answering(tuesday, scope: scope, .declined, comment: "Away"))
    #expect(try ["2027-01-04", "2027-01-05", "2027-01-06"].map { try occurrence(calendars, on: $0).myNote } == notes)
}

@Test func checkingOffOneDayOfASeriesLeavesTheOthersOpen() throws {
    let series = try stored(#"{"id":"plants","summary":"Water the plants","recurrence":["RRULE:FREQ=WEEKLY"],"start":\#(timed("2027-01-04 12:00")),"end":\#(timed("2027-01-04 12:30")),"extendedProperties":{"shared":{"monetaTodo":"t1"}}}"#)
    var calendars = loaded(series)
    let weeks = DateInterval(start: ny("2027-01-04 00:00"), end: ny("2027-01-19 00:00"))
    func days(_ events: [Event]) -> [Event] {
        let occurrences = Occurrences(events, zone: newYork)
        return occurrences.occurrences(in: weeks).map { occurrences.event($0) }
    }
    let first = try #require(days(calendars.events).first)
    var edit = EventEdit()
    edit.mark(done: true)
    calendars.apply(try calendars.editing(first, scope: .this, edit, zone: newYork))
    #expect(days(calendars.events).map(\.done) == [true, false, false])
    #expect(days(calendars.events).allSatisfy { $0.todo == "t1" && $0.inSeries })
    #expect(days(calendars.events.map { $0.done ? $0.cancelled : $0 }).map(\.done) == [false, false])
}
