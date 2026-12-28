import Foundation
import Testing

@testable import Moneta

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
private let buenosAires = TimeZone(identifier: "America/Argentina/Buenos_Aires")!

private func calendars(_ events: Event...) -> LoadedCalendars {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([CalendarListEntry(id: "work", name: "Work", color: "#9fe1e7", role: .owner)]))
    loaded.add(.events(events, calendar: "work"))
    return loaded
}

private func stored(_ start: String, _ end: String, rule: String? = nil) throws -> Event {
    let recurrence = rule.map { #","recurrence":["RRULE:\#($0)"]"# } ?? ""
    var event = try decode(Event.self, #"{"id":"e","summary":"Call","start":\#(start),"end":\#(end)\#(recurrence)}"#)
    event.calendar = "work"
    return event
}

private func found(_ loaded: LoadedCalendars, _ from: String, _ to: String, phone: TimeZone) -> [Event] {
    let occurrences = Occurrences(loaded.events, zone: phone)
    return occurrences.occurrences(in: DateInterval(start: at(from, phone), end: at(to, phone))).map(occurrences.event)
}

private func wall(_ date: Date, _ zone: TimeZone) -> String {
    String(date.formatted(Date.ISO8601FormatStyle(timeZone: zone).month().day().time(includingFractionalSeconds: false)).dropLast(3))
}

private func walls(_ loaded: LoadedCalendars, _ from: String, _ to: String, phone: TimeZone) -> [String] {
    found(loaded, from, to, phone: phone).map { wall($0.start.instant(in: phone), phone) }
}

private func dragged(_ event: Event, by hours: Double, phone: TimeZone) -> EventEdit {
    let start = event.start.instant(in: phone), end = event.end.instant(in: phone)
    var edit = EventEdit()
    edit.setTimes(start: start + hours * 3600, end: end + hours * 3600, allDay: false, from: (start, end, false), zone: phone)
    edit.displayZone = phone
    return edit
}

private func zones(_ event: Event) -> [TimeZone?] { [event.start.zone, event.end.zone] }

@Test func anEventMadeInAnotherZoneIsSentInThatZoneAndShownInThePhonesTime() throws {
    var edit = EventEdit()
    edit.id = "new"
    edit.setTimes(start: at("2027-01-12 09:00", tokyo), end: at("2027-01-12 10:00", tokyo), allDay: false, from: nil, zone: tokyo)
    (edit.startZone, edit.endZone) = (tokyo, tokyo)
    let sent = try edit.times(current: nil, userZone: losAngeles, defaultLength: 60)
    #expect(sent.start.wire["timeZone"]?.string == "Asia/Tokyo")
    #expect(sent.start.wire["dateTime"]?.string == "2027-01-12T00:00:00Z")
    var loaded = calendars()
    loaded.apply(try loaded.creating(edit, in: "work", zone: losAngeles))
    #expect(walls(loaded, "2027-01-11", "2027-01-12", phone: losAngeles) == ["01-11T16:00"])
    #expect(walls(loaded, "2027-01-12", "2027-01-13", phone: tokyo) == ["01-12T09:00"])
}

@Test func aFlightKeepsBothZonesWhenItMovesAndWhenOnlyItsEndZoneChanges() throws {
    let flight = try stored(timed("2027-01-12 21:00", newYork), timed("2027-01-13 09:00", buenosAires))
    var loaded = calendars(flight)
    let moved = try #require(try loaded.editing(flight, scope: .this, dragged(flight, by: 24, phone: losAngeles), zone: losAngeles).added.first)
    #expect(zones(moved) == [newYork, buenosAires])
    #expect(wall(moved.start.instant(in: newYork), newYork) == "01-13T21:00")
    #expect(wall(moved.end.instant(in: newYork), buenosAires) == "01-14T09:00")

    var edit = EventEdit()
    let start = flight.start.instant(in: newYork), end = flight.end.instant(in: newYork)
    edit.setTimes(start: start, end: end.keepingWallTime(from: buenosAires, to: london), allDay: false, from: (start, end, false), zone: newYork)
    edit.endZone = london
    loaded.apply(try loaded.editing(flight, scope: .this, edit, zone: losAngeles))
    let landed = try #require(loaded.events.first)
    #expect(zones(landed) == [newYork, london])
    #expect(landed.start.instant(in: newYork) == start)
    #expect(wall(landed.end.instant(in: newYork), london) == "01-13T09:00")
}

@Test func changingTheZoneAfterSavingKeepsTheClockAndMovesTheInstant() throws {
    let call = try stored(timed("2027-01-12 09:00", newYork), timed("2027-01-12 10:00", newYork))
    let start = call.start.instant(in: newYork), end = call.end.instant(in: newYork)
    var edit = EventEdit()
    edit.setTimes(
        start: start.keepingWallTime(from: newYork, to: tokyo), end: end.keepingWallTime(from: newYork, to: tokyo), allDay: false,
        from: (start, end, false), zone: tokyo)
    (edit.startZone, edit.endZone) = (tokyo, tokyo)
    var loaded = calendars(call)
    loaded.apply(try loaded.editing(call, scope: .this, edit, zone: newYork))
    #expect(zones(loaded.events[0]) == [tokyo, tokyo])
    #expect(walls(loaded, "2027-01-11", "2027-01-13", phone: newYork) == ["01-11T19:00"])
}

@Test func aPhoneInANewZoneShowsTimedEventsThereAndKeepsAllDayDates() throws {
    let call = try stored(timed("2027-01-12 23:30", newYork), timed("2027-01-13 00:30", newYork))
    #expect(found(calendars(call), "2027-01-12", "2027-01-13", phone: newYork).count == 1)
    #expect(found(calendars(call), "2027-01-13", "2027-01-14", phone: newYork).count == 1)
    #expect(found(calendars(call), "2027-01-12", "2027-01-13", phone: losAngeles).count == 1)
    #expect(found(calendars(call), "2027-01-13", "2027-01-14", phone: losAngeles).isEmpty)
    #expect(walls(calendars(call), "2027-01-13", "2027-01-14", phone: tokyo) == ["01-13T13:30"])
    let day = try stored(#"{"date":"2027-01-12"}"#, #"{"date":"2027-01-13"}"#)
    for phone in [newYork, losAngeles, tokyo, kolkata] {
        #expect(walls(calendars(day), "2027-01-10", "2027-01-15", phone: phone) == ["01-12T00:00"])
    }
}

@Test func aSeriesFollowsTheClockOfItsOwnZoneThroughEveryChange() throws {
    let series = try stored(timed("2027-03-02 09:00", newYork), timed("2027-03-02 10:00", newYork), rule: "FREQ=WEEKLY;BYDAY=TU")
    #expect(walls(calendars(series), "2027-03-01", "2027-04-01", phone: newYork) == ["03-02T09:00", "03-09T09:00", "03-16T09:00", "03-23T09:00", "03-30T09:00"])
    #expect(walls(calendars(series), "2027-03-01", "2027-04-01", phone: london) == ["03-02T14:00", "03-09T14:00", "03-16T13:00", "03-23T13:00", "03-30T14:00"])
    #expect(walls(calendars(series), "2027-03-01", "2027-04-01", phone: tokyo) == ["03-02T23:00", "03-09T23:00", "03-16T22:00", "03-23T22:00", "03-30T22:00"])
}

@Test func aSeriesFromAnotherZoneMovesAndEndsOnTheRightDays() throws {
    let series = try stored(timed("2027-01-05 09:00", tokyo), timed("2027-01-05 10:00", tokyo), rule: "FREQ=WEEKLY;BYDAY=TU")
    let loaded = calendars(series)
    let second = found(loaded, "2027-01-10", "2027-01-13", phone: losAngeles)[0]
    #expect(wall(second.start.instant(in: losAngeles), losAngeles) == "01-11T16:00")

    var one = loaded
    one.apply(try loaded.editing(second, scope: .this, dragged(second, by: 1, phone: losAngeles), zone: losAngeles))
    #expect(walls(one, "2027-01-04", "2027-01-20", phone: losAngeles) == ["01-04T16:00", "01-11T17:00", "01-18T16:00"])
    var all = loaded
    all.apply(try loaded.editing(second, scope: .all, dragged(second, by: 1, phone: losAngeles), zone: losAngeles))
    #expect(walls(all, "2027-01-04", "2027-01-20", phone: losAngeles) == ["01-04T17:00", "01-11T17:00", "01-18T17:00"])
    #expect(zones(all.events[0]) == [tokyo, tokyo])

    var without = loaded
    without.apply(try loaded.deleting(second, scope: .this, zone: losAngeles))
    #expect(walls(without, "2027-01-04", "2027-01-20", phone: losAngeles) == ["01-04T16:00", "01-18T16:00"])
    var ended = loaded
    ended.apply(try loaded.deleting(second, scope: .following, zone: losAngeles))
    #expect(walls(ended, "2027-01-04", "2027-02-20", phone: losAngeles) == ["01-04T16:00"])
}

@Test func anAllDayEventMovedFromAnotherZoneKeepsWholeDays() throws {
    let day = try stored(#"{"date":"2027-01-12"}"#, #"{"date":"2027-01-14"}"#)
    for phone in [losAngeles, tokyo, kolkata] {
        let start = day.start.instant(in: phone), end = day.end.instant(in: phone)
        var edit = EventEdit()
        edit.setTimes(start: start + 86_400, end: end + 86_400, allDay: true, from: (start, end, true), zone: phone)
        edit.displayZone = phone
        #expect(try plan(edit, current: day, zone: newYork) == ["start": "2027-01-13", "end": "2027-01-15"])
    }
}

@Test func anEventInTheRepeatedHourKeepsItsInstant() throws {
    let second = at("2027-11-07 00:30", newYork) + 7200
    var edit = EventEdit()
    edit.id = "new"
    edit.setTimes(start: second, end: second + 1800, allDay: false, from: nil, zone: newYork)
    var loaded = calendars()
    loaded.apply(try loaded.creating(edit, in: "work", zone: newYork))
    #expect(loaded.events[0].start.instant(in: newYork) == second)
}
