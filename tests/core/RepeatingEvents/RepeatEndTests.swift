import Foundation
import Testing

@testable import Moneta

private let march3 = RepeatEnd.on(DateComponents(year: 2027, month: 3, day: 3))

private func series(_ rule: String, start: String = timed("2027-01-04 09:00"), end: String = timed("2027-01-04 09:30")) throws -> LoadedCalendars {
    var event = try decode(Event.self, #"{"id":"s","summary":"Standup","start":\#(start),"end":\#(end),"recurrence":["\#(rule)"]}"#)
    event.calendar = "work"
    var loaded = LoadedCalendars()
    loaded.add(.calendars([try decode(CalendarListEntry.self, #"{"id":"work","summary":"Work","accessRole":"owner"}"#)]))
    loaded.add(.events([event], calendar: "work"))
    return loaded
}

private func occurrences(_ loaded: LoadedCalendars, zone: TimeZone = newYork) -> [Event] {
    let occurrences = Occurrences(loaded.events, zone: zone)
    return occurrences.occurrences(in: DateInterval(start: at("2027-01-01", zone), end: at("2028-01-01", zone))).map(occurrences.event)
}

private func change(_ loaded: LoadedCalendars, at index: Int, _ scope: Scope, _ configure: (inout EventEdit) -> Void) throws -> LoadedCalendars {
    var edit = EventEdit()
    edit.id = "next"
    configure(&edit)
    var changed = loaded
    changed.apply(try loaded.editing(occurrences(loaded)[index], scope: scope, edit, zone: newYork))
    return changed
}

private func rule(_ loaded: LoadedCalendars, _ id: String = "s") -> String? {
    loaded.events.first { $0.id == id }?.recurrence?.first
}

@Test(arguments: [
    ("RRULE:FREQ=DAILY", newYork, RepeatEnd.never),
    ("RRULE:FREQ=DAILY;COUNT=10", newYork, .after(10)),
    ("RRULE:FREQ=WEEKLY;UNTIL=20270303;BYDAY=TU", newYork, march3),
    ("RRULE:FREQ=WEEKLY;UNTIL=20270304T045959Z;BYDAY=TU", newYork, march3),
    ("RRULE:FREQ=WEEKLY;UNTIL=20270303T145959Z;BYDAY=TU", TimeZone(identifier: "Asia/Tokyo")!, march3),
    ("RRULE:FREQ=WEEKLY;UNTIL=20270303T235959;BYDAY=TU", losAngeles, march3),
])
func anEndIsReadInTheZoneOfTheEvent(rule: String, zone: TimeZone, expected: RepeatEnd) {
    #expect(RepeatEnd(rules: ["EXDATE:20270105T140000Z", rule], in: zone) == expected)
}

@Test func removingTheEndKeepsTheRestOfTheRule() {
    #expect(RepeatEnd.removed(from: "RRULE:FREQ=WEEKLY;WKST=MO;UNTIL=20270304T045959Z;BYDAY=TU") == "RRULE:FREQ=WEEKLY;WKST=MO;BYDAY=TU")
    #expect(RepeatEnd.removed(from: "RRULE:FREQ=DAILY;COUNT=3") == "RRULE:FREQ=DAILY")
}

@Test(arguments: [(false, "UNTIL=20270304T045959Z"), (true, "UNTIL=20270303")])
func aNewSeriesEndsOnTheChosenDayInTheFormOfItsType(allDay: Bool, expected: String) throws {
    var edit = EventEdit()
    edit.id = "new"
    edit.start = at(allDay ? "2027-01-04" : "2027-01-04 21:00", newYork)
    edit.end = at(allDay ? "2027-01-05" : "2027-01-04 22:00", newYork)
    edit.allDay = allDay
    edit.startZone = newYork
    edit.recurrence = ["RRULE:FREQ=DAILY"]
    edit.ends = march3
    let made = try #require(try series("RRULE:FREQ=DAILY").creating(edit, in: "work", zone: losAngeles).added.first)
    #expect(made.recurrence == ["RRULE:FREQ=DAILY;" + expected])
    #expect(RepeatEnd(rules: made.recurrence!, in: newYork) == march3)
}

@Test func changingTheEndKeepsTheRest() throws {
    let counted = try series("RRULE:FREQ=MONTHLY;BYSETPOS=-1;BYDAY=MO,TU;COUNT=5", start: timed("2027-01-26 09:00"), end: timed("2027-01-26 10:00"))
    #expect(rule(try change(counted, at: 1, .all) { $0.ends = .after(3) }) == "RRULE:FREQ=MONTHLY;COUNT=3;BYSETPOS=-1;BYDAY=MO,TU")
    #expect(rule(try change(counted, at: 1, .all) { $0.ends = .never }) == "RRULE:FREQ=MONTHLY;BYSETPOS=-1;BYDAY=MO,TU")
    #expect(rule(try change(counted, at: 1, .all) { $0.ends = .day(of: at("2027-06-30", newYork), in: newYork) }) == "RRULE:FREQ=MONTHLY;UNTIL=20270701T035959Z;BYSETPOS=-1;BYDAY=MO,TU")
}

@Test func aDayBeforeTheFirstOccurrenceEndsTheSeriesOnTheFirst() throws {
    let changed = try change(try series("RRULE:FREQ=DAILY"), at: 0, .all) { $0.ends = .day(of: at("2026-12-01", newYork), in: newYork) }
    #expect(occurrences(changed).count == 1)
}

@Test func movingASeriesKeepsItsNumberOfOccurrences() throws {
    for text in ["RRULE:FREQ=DAILY;COUNT=10", "RRULE:FREQ=DAILY;UNTIL=20270114T045959Z"] {
        let moved = try change(try series(text), at: 2, .all) { $0.start = at("2027-01-06 20:00", newYork); $0.end = at("2027-01-06 21:00", newYork) }
        #expect(occurrences(moved).count == 10)
        #expect(rule(moved) == text)
    }
}

@Test func movingAWeeklySeriesAndChangingItsEndFollowsTheNewDay() throws {
    let moved = try change(try series("RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=10"), at: 0, .all) {
        $0.start = at("2027-01-06 09:00", newYork)
        $0.end = at("2027-01-06 09:30", newYork)
        $0.ends = .after(4)
    }
    #expect(rule(moved) == "RRULE:FREQ=WEEKLY;COUNT=4;BYDAY=WE")
    #expect(occurrences(moved).count == 4)
}

@Test func aSeriesMadeAllDayKeepsItsLastDay() throws {
    let made = try change(try series("RRULE:FREQ=DAILY;UNTIL=20270304T045959Z"), at: 0, .all) {
        $0.setTimes(start: at("2027-01-04", newYork), end: at("2027-01-05", newYork), allDay: true,
                    from: (at("2027-01-04 09:00", newYork), at("2027-01-04 09:30", newYork), false), zone: newYork)
    }
    #expect(rule(made) == "RRULE:FREQ=DAILY;UNTIL=20270303")
    let withEnd = try change(made, at: 0, .all) {
        $0.setTimes(start: at("2027-01-04 09:00", newYork), end: at("2027-01-04 10:00", newYork), allDay: false,
                    from: (at("2027-01-04", newYork), at("2027-01-05", newYork), true), zone: newYork)
        $0.ends = .day(of: at("2027-01-10", newYork), in: newYork)
    }
    #expect(rule(withEnd) == "RRULE:FREQ=DAILY;UNTIL=20270111T045959Z")
}

@Test func splittingACountedSeriesSharesTheCount() throws {
    let ten = try series("RRULE:FREQ=DAILY;COUNT=10")
    let moved = try change(ten, at: 3, .following) { $0.start = at("2027-01-07 15:00", newYork); $0.end = at("2027-01-07 15:30", newYork) }
    #expect(rule(moved) == "RRULE:FREQ=DAILY;COUNT=3")
    #expect(rule(moved, "next") == "RRULE:FREQ=DAILY;COUNT=7")
    let samePattern = try change(ten, at: 3, .following) { $0.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=TH"]; $0.ends = .after(10) }
    #expect(rule(samePattern, "next") == "RRULE:FREQ=WEEKLY;COUNT=7;BYDAY=TH")
    let longer = try change(ten, at: 3, .following) { $0.ends = .after(12) }
    #expect(rule(longer) == "RRULE:FREQ=DAILY;COUNT=3")
    #expect(rule(longer, "next") == "RRULE:FREQ=DAILY;COUNT=12")
    let endless = try change(ten, at: 3, .following) { $0.ends = .never }
    #expect(rule(endless, "next") == "RRULE:FREQ=DAILY")
}

@Test func anEndChangeIsNotOfferedForOneOccurrence() throws {
    let loaded = try series("RRULE:FREQ=DAILY;COUNT=10")
    var edit = EventEdit()
    edit.ends = .after(4)
    #expect(loaded.scopes(for: occurrences(loaded)[2], edit: edit, zone: newYork) == [.following, .all])
}
