import Foundation
import Testing

@testable import Moneta

private let home = PhoneCalendars.Calendar(id: "home", name: "Home", color: "#111111", source: "iCloud", mine: true)
private let work = PhoneCalendars.Calendar(id: "work", name: "Me@Example.com", color: "#222222", source: "Gmail", mine: true)
private let holidays = PhoneCalendars.Calendar(id: "days", name: "Holidays", color: "#333333", source: "Gmail", mine: false)

private func item(
    _ id: String, _ calendar: String = "home", from start: String = "2027-01-04 09:00", to end: String = "2027-01-04 10:00", allDay: Bool = false,
    guests: [PhoneCalendars.Guest] = []
) -> PhoneCalendars.Item {
    PhoneCalendars.Item(
        id: id, uid: "uid-\(id)", calendar: calendar, title: id, start: at(start, newYork), end: at(end, newYork), allDay: allDay, zone: allDay ? nil : newYork,
        place: "Cafe", notes: "", free: false, guests: guests)
}

@Test func calendarsOfThePhoneCanBeReadButNotChanged() throws {
    var loaded = LoadedCalendars()
    let me = PhoneCalendars.Guest(email: "me@example.com", name: nil, answer: .accepted, me: true)
    PhoneCalendars([home], items: [item("run", guests: [me]), item("trip", from: "2027-01-05 00:00", to: "2027-01-06 23:59", allDay: true)], zone: newYork).add(to: &loaded)
    let calendar = try #require(loaded.calendars.first)
    #expect(!calendar.writable && !calendar.owned && calendar.account == PhoneCalendars.account && calendar.selected == true)
    let run = try #require(loaded.events.first { $0.summary == "run" }), trip = try #require(loaded.events.first { $0.summary == "trip" })
    #expect(run.start.instant(in: newYork) == at("2027-01-04 09:00", newYork) && run.start.zone == newYork)
    #expect(run.location == "Cafe" && run.description == nil && run.color == "#111111" && run.myAnswer == .accepted)
    #expect(trip.start.isDay && trip.end.instant(in: newYork) == at("2027-01-07 00:00", newYork))
}

@Test func anAccountAlreadyConnectedIsNotShownTwice() {
    let phone = PhoneCalendars([home, work, holidays], items: [item("a"), item("b", "work"), item("c", "days")])
    var loaded = LoadedCalendars()
    phone.without(["me@example.com"]).add(to: &loaded)
    #expect(loaded.events.map(\.summary) == ["a"])
    #expect(phone.without([]).mine.count == 2)
}

@Test func everyDayOfARepeatingPhoneEventKeepsItsOwnId() {
    var loaded = LoadedCalendars()
    PhoneCalendars([home], items: [item("gym"), item("gym", from: "2027-01-05 09:00", to: "2027-01-05 10:00")]).add(to: &loaded)
    #expect(Set(loaded.events.map(\.id)).count == 2)
}
