import Foundation
import Testing

@testable import Moneta

private let me = #"{"email":"me@example.com","self":true,"organizer":true,"responseStatus":"accepted"}"#
private let jo = #"{"email":"jo@example.com"}"#
private let sam = #"{"email":"sam@example.com"}"#
private let studio = #"{"email":"room@example.com","resource":true}"#
private let mine = #""organizer":{"email":"me@example.com","self":true}"#
private let theirs = #""organizer":{"email":"jo@example.com"}"#
private let before = at("2027-01-04 08:00", newYork)

private func meeting(_ attendees: [String], organizer: String = mine, rules: String? = nil) throws -> Event {
    let recurrence = rules.map { #","recurrence":["\#($0)"]"# } ?? ""
    var event = try decode(Event.self, #"""
        {"id":"one","start":\#(timed("2027-01-04 12:00")),"end":\#(timed("2027-01-04 13:00")),\#(organizer),
        "attendees":[\#(attendees.joined(separator: ","))]\#(recurrence)}
        """#)
    event.calendar = "work"
    return event
}

private func news(_ stored: Event, on event: Event? = nil, scope: Scope = .this, now: Date = before, edit: EventEdit?) -> GuestNews? {
    var loaded = LoadedCalendars()
    loaded.add(.events([stored], calendar: "work"))
    return loaded.guestNews(of: event ?? stored, scope: scope, edit: edit, zone: newYork, now: now)
}

private func edit(_ configure: (inout EventEdit) -> Void) -> EventEdit {
    var edit = EventEdit()
    configure(&edit)
    return edit
}

@Test func deletingMyEventAsksAboutTheOtherGuestsButNotMeOrARoom() throws {
    #expect(news(try meeting([me, jo, sam, studio]), edit: nil) == GuestNews(guests: 2, details: []))
    #expect(news(try meeting([me, studio]), edit: nil) == nil)
    #expect(news(try meeting([]), edit: nil) == nil)
}

@Test func anInviteSomeoneElseSentIsNeverAskedAbout() throws {
    #expect(news(try meeting([jo, me], organizer: theirs), edit: nil) == nil)
}

@Test func changesGuestsCareAboutAreNamed() throws {
    let event = try meeting([me, jo])
    let everything = edit {
        $0.title = "Lunch"; $0.start = at("2027-01-05 12:00", newYork); $0.location = "Cafe"
        $0.description = "Bring notes"; $0.meet = true; $0.removeGuests = ["jo@example.com"]
    }
    #expect(news(event, edit: everything)?.details == [.title, .time, .place, .notes, .videoLink, .guests])
    #expect(news(event, edit: edit { $0.recurrence = ["RRULE:FREQ=DAILY"] })?.details == [.time])
}

@Test func changesOnlyIMakeForMyselfDoNotAsk() throws {
    let personal = edit {
        $0.colorId = "5"; $0.availability = .free; $0.visibility = .private; $0.calendar = "home"
        $0.reminders = Event.Reminders(useDefault: true)
    }
    #expect(news(try meeting([me, jo]), edit: personal) == nil)
}

@Test func invitingSomeoneAsksBeforeAnyoneIsEmailed() throws {
    let invite = edit { $0.title = "Lunch"; $0.invite(["sam@example.com"]) }
    #expect(news(try meeting([me, jo]), edit: invite) == GuestNews(guests: 2, details: [.title, .guests]))
    #expect(news(try meeting([]), edit: invite)?.guests == 1)
    #expect(news(try meeting([me, jo]), now: at("2027-01-04 14:00", newYork), edit: invite) != nil)
}

@Test func aPastEventAsksOnlyWhenItMovesToTheFuture() throws {
    let event = try meeting([me, jo])
    let after = at("2027-01-04 14:00", newYork)
    #expect(news(event, now: after, edit: nil) == nil)
    #expect(news(event, now: after, edit: edit { $0.title = "Lunch" }) == nil)
    #expect(news(event, now: after, edit: edit { $0.start = at("2027-01-05 12:00", newYork) }) != nil)
}

@Test(arguments: [("RRULE:FREQ=DAILY", true), ("RRULE:FREQ=DAILY;COUNT=3", false)])
func aPastOccurrenceAsksForTheSeriesWhileItStillRuns(rule: String, asks: Bool) throws {
    let series = try meeting([me, jo], rules: rule)
    let occurrences = Occurrences([series], zone: newYork)
    let first = occurrences.event(try #require(occurrences.occurrences(in: DateInterval(start: before, duration: 86_400)).first))
    let later = at("2027-01-10 08:00", newYork)
    #expect(news(series, on: first, scope: .this, now: later, edit: nil) == nil)
    #expect((news(series, on: first, scope: .all, now: later, edit: nil) != nil) == asks)
    #expect((news(series, on: first, scope: .following, now: later, edit: nil) != nil) == asks)
}

@Test func makingAGuestOptionalAsksWithoutCountingThemTwice() throws {
    let optional = edit { $0.optionalGuests = ["jo@example.com"] }
    #expect(news(try meeting([me, jo, sam]), edit: optional) == GuestNews(guests: 2, details: [.guests]))
    #expect(optional.notify == .none)
    let invited = edit { $0.invite([], optional: ["kim@example.com"]) }
    #expect(invited.notify == .all)
    #expect(news(try meeting([me, jo]), edit: invited)?.guests == 2)
}
