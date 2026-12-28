import Foundation
import Testing

@testable import Moneta

private let winter = at("2027-01-15 12:00", newYork)
private let search = ZoneSearch(locale: Locale(identifier: "en_US"), now: winter)
private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

private func first(_ query: String) -> String? { search.places(matching: query).first?.city }

@Test(arguments: [
    ("tok", "Tokyo"), ("new y", "New York"), ("sao paulo", "Sao Paulo"), ("port au", "Port-au-Prince"), ("JST", "Tokyo"), ("pst", "Los Angeles"),
    ("PDT", "Los Angeles"), ("utc", "UTC"), ("est", "New York"), ("japan", "Tokyo"), ("ist", "Kolkata"), ("GMT+5:45", "Kathmandu"), (" lond ", "London"),
])
func aZoneIsFoundByCityCountryAbbreviationOrOffset(query: String, city: String) {
    #expect(first(query) == city)
}

@Test func everyZoneOfACountryIsFound() {
    let cities = search.places(matching: "united states").map(\.city)
    #expect(cities.contains("New York"))
    #expect(cities.contains("Honolulu"))
    #expect(cities.count > 20)
}

@Test func anUnknownNameFindsNothingAndNoNameFindsEverythingInOrder() {
    #expect(search.places(matching: "qqqq").isEmpty)
    let all = search.places(matching: " ").map(\.city)
    #expect(all.count > 400)
    #expect(all.prefix(2) == ["Abidjan", "Accra"])
}

@Test(arguments: [
    ("Asia/Tokyo", "Tokyo", "Japan"), ("America/Argentina/Buenos_Aires", "Buenos Aires", "Argentina"), ("GMT", "UTC", nil), ("Etc/UTC", "UTC", nil),
])
func aZoneIsNamedByItsCity(identifier: String, city: String, country: String?) throws {
    let place = ZoneSearch.Place(try #require(TimeZone(identifier: identifier)), locale: Locale(identifier: "en_US"))
    #expect(place.city == city)
    #expect(place.country == country)
}

@Test func anOffsetFollowsTheClockChange() {
    #expect(ZoneSearch.offset(of: newYork, at: winter) == "GMT-5")
    #expect(ZoneSearch.offset(of: newYork, at: at("2027-07-01", newYork)) == "GMT-4")
    #expect(ZoneSearch.offset(of: kolkata, at: winter) == "GMT+5:30")
    #expect(ZoneSearch.offset(of: london, at: winter) == "GMT")
}

@Test func anotherZoneKeepsTheWallTime() {
    #expect(at("2027-01-15 09:30", newYork).keepingWallTime(from: newYork, to: tokyo) == at("2027-01-15 09:30", tokyo))
    #expect(at("2027-03-28 01:30", newYork).keepingWallTime(from: newYork, to: london) == at("2027-03-28 02:30", london))
}

private func standup(_ zone: TimeZone = newYork, calendars: inout LoadedCalendars) throws -> [Event] {
    var event = try decode(Event.self, #"{"id":"s","start":\#(timed("2027-03-08 09:00", zone)),"end":\#(timed("2027-03-08 09:30", zone)),"recurrence":["RRULE:FREQ=WEEKLY;BYDAY=MO"]}"#)
    event.calendar = "work"
    calendars.add(.calendars([try decode(CalendarListEntry.self, #"{"id":"work","summary":"Work"}"#)]))
    calendars.add(.events([event], calendar: "work"))
    let occurrences = Occurrences([event], zone: newYork)
    return occurrences.occurrences(in: DateInterval(start: at("2027-03-01", newYork), end: at("2027-04-30", newYork))).map(occurrences.event)
}

private func walls(_ loaded: LoadedCalendars, in zone: TimeZone) -> [String] {
    Occurrences(loaded.events, zone: newYork).occurrences(in: DateInterval(start: at("2027-03-01", newYork), end: at("2027-04-07", newYork))).map {
        $0.start.formatted(Date.ISO8601FormatStyle(timeZone: zone).month().day().time(includingFractionalSeconds: false))
    }
}

@Test func aSeriesPutInAnotherZoneKeepsItsWallTimeThroughBothClockChanges() throws {
    var loaded = LoadedCalendars()
    let second = try standup(calendars: &loaded)[1]
    var edit = EventEdit()
    let start = second.start.instant(in: newYork).keepingWallTime(from: newYork, to: london)
    edit.setTimes(start: start, end: start + 1800, allDay: false, from: (second.start.instant(in: newYork), second.end.instant(in: newYork), false), zone: london)
    edit.startZone = london
    edit.endZone = london
    #expect(loaded.scopes(for: second, edit: edit, zone: newYork) == [.this, .following, .all])
    loaded.apply(try loaded.editing(second, scope: .all, edit, zone: newYork))
    #expect(walls(loaded, in: london) == ["03-08T09:00:00", "03-15T09:00:00", "03-22T09:00:00", "03-29T09:00:00", "04-05T09:00:00"])
    #expect(loaded.events.first?.recurrence == ["RRULE:FREQ=WEEKLY;BYDAY=MO"])
    #expect(loaded.events.first?.start.zone == london)
    #expect(loaded.events.first?.end.zone == london)
}

@Test func aTimeChangeInTheZoneOfTheEventStillOffersEveryEvent() throws {
    var loaded = LoadedCalendars()
    let second = try standup(tokyo, calendars: &loaded)[1]
    var edit = EventEdit()
    edit.start = at("2027-03-15 15:00", tokyo)
    edit.end = at("2027-03-15 15:30", tokyo)
    #expect(!loaded.scopes(for: second, edit: edit, zone: newYork).contains(.all))
    edit.startZone = tokyo
    #expect(loaded.scopes(for: second, edit: edit, zone: newYork).contains(.all))
    loaded.apply(try loaded.editing(second, scope: .all, edit, zone: newYork))
    #expect(walls(loaded, in: tokyo).allSatisfy { $0.hasSuffix("15:00:00") })
}
