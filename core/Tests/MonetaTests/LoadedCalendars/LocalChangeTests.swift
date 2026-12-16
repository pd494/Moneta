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

@Test func aCreatedEventAppearsWithItsCalendarColorAndUndoRemovesIt() throws {
    var calendars = loaded()
    let change = try calendars.creating(edit { $0.id = "new"; $0.title = "Plan"; $0.start = ny("2027-01-05 10:00"); $0.end = ny("2027-01-05 11:15") }, in: "home", zone: newYork)
    calendars.apply(change)
    let made = try #require(calendars.events.first { $0.id == "new" })
    #expect(made.calendar == "home")
    #expect(made.color == "#f691b2")
    #expect(made.start.instant(in: newYork) == ny("2027-01-05 10:00"))
    #expect(made.end.instant(in: newYork) == ny("2027-01-05 11:15"))
    calendars.apply(change.reversed)
    #expect(calendars.events.isEmpty)
}

@Test func aCreatedAllDayEventCoversItsDay() throws {
    let change = try loaded().creating(edit { $0.id = "day"; $0.allDay = true; $0.start = ny("2027-01-05"); $0.end = ny("2027-01-06"); $0.startZone = newYork }, in: "work", zone: newYork)
    let made = try #require(change.added.first)
    #expect(made.start.isDay)
    #expect(made.start.instant(in: newYork) == ny("2027-01-05"))
    #expect(made.end.instant(in: newYork) == ny("2027-01-06"))
}

@Test func aMovedEventRollsBackToItsOldTimeAndTitle() throws {
    var calendars = loaded(try single())
    let change = try calendars.editing(try single(), scope: .this, edit { $0.title = "Late lunch"; $0.start = ny("2027-01-05 14:00"); $0.end = ny("2027-01-05 15:30") }, zone: newYork)
    calendars.apply(change)
    #expect(starts(calendars, "2027-01-04", "2027-01-06") == ["Late lunch 01-05T14:00:00"])
    calendars.apply(change.reversed)
    #expect(starts(calendars, "2027-01-04", "2027-01-06") == ["Lunch 01-04T12:00:00"])
}

@Test func aCalendarChangeMovesTheEventAndTakesTheNewColor() throws {
    var calendars = loaded(try single())
    calendars.apply(try calendars.editing(try single(), scope: .this, edit { $0.calendar = "home" }, zone: newYork))
    let moved = try #require(calendars.events.first)
    #expect(calendars.events.count == 1)
    #expect(moved.calendar == "home")
    #expect(moved.color == "#f691b2")
}

@Test func thisOccurrenceMovesAloneAndUndoBringsItBack() throws {
    var calendars = loaded(try daily())
    let tuesday = try occurrence(calendars, on: "2027-01-05")
    let change = try calendars.editing(tuesday, scope: .this, edit { $0.start = ny("2027-01-05 11:00"); $0.end = ny("2027-01-05 11:30") }, zone: newYork)
    calendars.apply(change)
    #expect(starts(calendars, "2027-01-04", "2027-01-07") == ["Standup 01-04T09:00:00", "Standup 01-05T11:00:00", "Standup 01-06T09:00:00"])
    calendars.apply(change.reversed)
    #expect(starts(calendars, "2027-01-04", "2027-01-07") == ["Standup 01-04T09:00:00", "Standup 01-05T09:00:00", "Standup 01-06T09:00:00"])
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
    calendars.apply(change.reversed)
    #expect(starts(calendars, "2027-01-04", "2027-01-08").allSatisfy { $0.hasPrefix("Standup") && $0.hasSuffix("09:00:00") })
}

@Test func deletingOneOccurrenceLeavesTheOthers() throws {
    var calendars = loaded(try daily())
    let change = try calendars.deleting(try occurrence(calendars, on: "2027-01-05"), scope: .this, zone: newYork)
    calendars.apply(change)
    #expect(starts(calendars, "2027-01-04", "2027-01-07") == ["Standup 01-04T09:00:00", "Standup 01-06T09:00:00"])
    calendars.apply(change.reversed)
    #expect(starts(calendars, "2027-01-04", "2027-01-07").count == 3)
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
    #expect(starts(calendars, "2027-01-05", "2027-01-09") == ["Standup 01-05T09:00:00", "Standup 01-07T09:00:00", "Standup 01-08T09:00:00"])
}

@Test func renamingAllKeepsItsExceptions() throws {
    var calendars = try withExceptions()
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-04"), scope: .all, edit { $0.title = "Sync" }, zone: newYork))
    #expect(starts(calendars, "2027-01-06", "2027-01-09") == ["Sync 01-06T09:00:00", "Demo 01-08T09:00:00"])
}

@Test func movingAllToAnotherCalendarLeavesNoExceptionsBehind() throws {
    var calendars = try withExceptions()
    calendars.apply(try calendars.editing(try occurrence(calendars, on: "2027-01-04"), scope: .all, edit { $0.calendar = "home" }, zone: newYork))
    #expect(calendars.events.allSatisfy { $0.calendar == "home" })
}

@Test func aSplitWithoutANewIdIsRefused() throws {
    let calendars = loaded(try daily())
    #expect(throws: HTTPError.self) {
        try calendars.editing(try occurrence(calendars, on: "2027-01-06"), scope: .following, edit { $0.title = "Sync" }, zone: newYork)
    }
}
