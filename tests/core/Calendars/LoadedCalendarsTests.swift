import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, ##"{"id":"work","summary":"Work","backgroundColor":"#9fe1e7","selected":true}"##)
private let home = try! decode(CalendarListEntry.self, ##"{"id":"home","summary":"Home","backgroundColor":"#f691b2"}"##)

private func read(_ json: String, in calendar: CalendarListEntry) throws -> Event? {
    EventCache.event(from: try Event.stored(decode([String: JSON].self, json)), in: calendar, colors: ["11": "#dc2127"])
}

private func item(_ json: String, in calendar: CalendarListEntry = work) throws -> Event {
    try #require(try read(json, in: calendar))
}

private func named(_ id: String, in calendar: CalendarListEntry = work) throws -> Event {
    try item(#"{"id":"\#(id)","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#, in: calendar)
}

@Test func aCalendarListReplacesTheCalendarsAndDropsTheMissingOnes() throws {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work, home]))
    loaded.add(.events([try named("a"), try named("gone")], calendar: "work"))
    loaded.add(.events([try named("b", in: home)], calendar: "home"))
    loaded.add(.events([try named("a")], calendar: "work"))
    #expect(Set(loaded.events.map(\.id)) == ["a", "b"])
    loaded.add(.calendars([home]))
    #expect(loaded.calendars.map(\.name) == ["Home"])
    #expect(loaded.events.map(\.id) == ["b"])
}

@Test func anEventThatFailsToDecodeIsSkipped() throws {
    #expect(try read(#"{"id":"broken","start":{"date":"soon"}}"#, in: work) == nil)
}

@Test func aCalendarListOfOneAccountLeavesTheOtherAccountAlone() throws {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work, home], account: "one"))
    loaded.add(.events([try named("mine")], calendar: "work", account: "one"))
    loaded.add(.calendars([work], account: "two"))
    loaded.add(.events([try named("shared")], calendar: "work", account: "two"))
    loaded.add(.calendars([], account: "one"))
    #expect(loaded.events.map(\.id) == ["shared"])
}

@Test func changesReplaceOnlyTheEventsTheyName() throws {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work]))
    let exception = try item(#"{"id":"s_1","status":"cancelled","recurringEventId":"s","originalStartTime":\#(timed("2027-01-11 09:00"))}"#)
    loaded.add(.events([try named("a"), try named("b"), try named("s"), exception], calendar: "work"))
    loaded.add(.changes([try named("a"), try named("c")], deleted: ["s"], calendar: "work", account: nil))
    #expect(loaded.events.map(\.id).sorted() == ["a", "b", "c"])
}

@Test func theSameCalendarListChangesNothingAndANewColorRepaintsItsEvents() throws {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work]))
    loaded.add(.events([try named("a"), try item(#"{"id":"own","colorId":"11","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#)], calendar: "work"))
    let repeated = loaded.add(.calendars([work]))
    #expect(!repeated)
    let repainted = loaded.add(.calendars([try decode(CalendarListEntry.self, ##"{"id":"work","summary":"Work","backgroundColor":"#000000"}"##)]))
    #expect(repainted)
    #expect(loaded.events.compactMap(\.color) == ["#000000", "#dc2127"])
}

@Test func anEventTakesItsOwnColorOrElseItsCalendarColor() throws {
    #expect(try item(#"{"id":"a","colorId":"11","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#).color == "#dc2127")
    #expect(try item(#"{"id":"b","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#).color == "#9fe1e7")
}

@Test func aCancelledInstanceKeepsItsOriginalDate() throws {
    let cancelled = try item(#"{"id":"s_1","status":"cancelled","recurringEventId":"s","originalStartTime":\#(timed("2027-01-11 09:00"))}"#)
    #expect(cancelled.status == "cancelled")
    #expect(cancelled.start.instant(in: .gmt) == at("2027-01-11 09:00", newYork))
}

@Test(arguments: ["Pacific/Kiritimati", "Asia/Tokyo", "Europe/London", "America/Los_Angeles", "Pacific/Pago_Pago"])
func anAllDayEventStaysOnItsDateInEveryZone(_ identifier: String) throws {
    let zone = try #require(TimeZone(identifier: identifier))
    let newYear = try named("newYear")
    let calendar = Calendar.gregorian(zone)
    let start = newYear.start.instant(in: zone)
    #expect(calendar.dateComponents([.year, .month, .day, .hour], from: start) == DateComponents(year: 2027, month: 1, day: 1, hour: 0))
    #expect(calendar.dateComponents([.day], from: start, to: newYear.end.instant(in: zone)).day == 1)
}

private func twoAccounts(one: [String], two: [String], role: String = "owner") throws -> LoadedCalendars {
    let mine = try decode(CalendarListEntry.self, #"{"id":"mine","summary":"Mine","accessRole":"owner"}"#)
    let job = try decode(CalendarListEntry.self, #"{"id":"job","summary":"Job","accessRole":"\#(role)"}"#)
    var loaded = LoadedCalendars()
    loaded.add(.accounts(["one", "two"]))
    for (calendar, account, items) in [(job, "two", two), (mine, "one", one)] {
        loaded.add(.calendars([calendar], account: account))
        loaded.add(.events(try items.map { try item($0, in: calendar.owned(by: account)) }, calendar: calendar.id, account: account))
    }
    return loaded
}

private func copy(_ id: String, _ extra: String = "") -> String {
    #"{"id":"\#(id)","iCalUID":"shared","start":\#(timed("2027-01-04 09:00")),"end":\#(timed("2027-01-04 09:30"))\#(extra)}"#
}

private let guest = #","attendees":[{"email":"me@example.com","self":true,"responseStatus":"accepted"}]"#

@Test func anEventOnTwoAccountsShowsOnceOnTheOneYouCanChange() throws {
    let loaded = try twoAccounts(one: [copy("invite", guest)], two: [copy("own")])
    #expect(loaded.calendars.map(\.id) == ["mine", "job"])
    #expect(loaded.events(shownIn: ["mine", "job"]).map(\.id) == ["own"])
    #expect(loaded.events(shownIn: ["mine"]).map(\.id) == ["invite"])
    #expect(try twoAccounts(one: [copy("invite", guest)], two: [copy("own")], role: "reader").events(shownIn: ["mine", "job"]).map(\.id) == ["invite"])
}

@Test func deletingAnEventOnTwoAccountsTakesItsCopyOffTheCalendarToo() throws {
    let daily = #","recurrence":["RRULE:FREQ=DAILY"]"#, slot = #","recurringEventId":"own","originalStartTime":\#(timed("2027-01-04 09:00"))"#
    for (invite, own, scope) in [(copy("invite", guest), [copy("own")], Scope.this), (copy("invite", guest + daily), [copy("own", daily), copy("own_1", slot)], .all)] {
        var loaded = try twoAccounts(one: [invite], two: own)
        let shown = try #require(loaded.events(shownIn: ["mine", "job"]).last)
        loaded.apply(try loaded.deleting(shown, scope: scope, zone: .gmt))
        #expect(loaded.events(shownIn: ["mine", "job"]).isEmpty)
    }
}

@Test func aDeclinedCopyGivesWayToTheOneYouAccepted() throws {
    let declined = guest.replacing("accepted", with: "declined")
    #expect(try twoAccounts(one: [copy("no", declined)], two: [copy("yes", guest)]).events(shownIn: ["mine", "job"]).map(\.id) == ["yes"])
}

@Test func aSeriesOnOneAccountReplacesItsSingleOccurrencesOnTheOther() throws {
    let slot = #","recurringEventId":"s","originalStartTime":\#(timed("2027-01-04 09:00"))"#
    let loaded = try twoAccounts(one: [copy("s_1", slot)], two: [copy("s", #","recurrence":["RRULE:FREQ=DAILY"]"#), copy("s_2", slot)])
    #expect(Set(loaded.events(shownIn: ["mine", "job"]).map(\.id)) == ["s", "s_2"])
}

@Test func aCalendarOnTwoAccountsShowsTheOneWithMoreAccess() throws {
    let reader = try decode(CalendarListEntry.self, #"{"id":"team","summary":"Team","accessRole":"reader"}"#)
    let writer = try decode(CalendarListEntry.self, #"{"id":"team","summary":"Team","accessRole":"writer"}"#)
    var loaded = LoadedCalendars()
    for (calendar, account) in [(reader, "one"), (writer, "two")] {
        loaded.add(.calendars([calendar], account: account))
        loaded.add(.events([try named(account, in: calendar)], calendar: "team", account: account))
    }
    #expect(loaded.calendars.map(\.account) == ["two"])
    #expect(loaded.events.map(\.id) == ["two"])
    loaded.add(.unavailable(account: "two"))
    #expect(loaded.events.map(\.id) == ["one"])
    loaded.add(.calendars([writer], account: "two"))
    #expect(loaded.events.map(\.id) == ["two"])
    loaded.add(.accounts(["one"]))
    #expect(loaded.events.map(\.id) == ["one"])
}

@Test func aNewCalendarColorReachesItsEventsButNotTheirOwnColors() throws {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work, home]))
    let own = try item(#"{"id":"own","colorId":"11","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#)
    loaded.add(.events([try named("plain"), own], calendar: "work"))
    loaded.add(.events([try named("other", in: home)], calendar: "home"))
    loaded.replace(work.applying(CalendarEdit(color: "#16a765")))
    let colors = Dictionary(uniqueKeysWithValues: loaded.events.map { ($0.id, $0.color) })
    #expect(colors == ["plain": "#16a765", "own": "#dc2127", "other": "#f691b2"])
    #expect(loaded.calendars.map(\.backgroundColor) == ["#16a765", "#f691b2"])
}

@Test func eventsYouChoseToHideStayAway() throws {
    let loaded = try twoAccounts(
        one: [
            copy("no", guest.replacing("accepted", with: "declined")).replacing("shared", with: "1"),
            copy("open", guest.replacing("accepted", with: "needsAction")).replacing("shared", with: "2"),
            copy("mail", #","eventType":"fromGmail""#).replacing("shared", with: "3"), copy("own").replacing("shared", with: "4"),
        ], two: [])
    func shown(_ change: (inout ShownEvents) -> Void) -> Set<String> {
        var preferences = ShownEvents()
        change(&preferences)
        return Set(loaded.events(shownIn: ["mine"], with: preferences).map(\.id))
    }
    #expect(shown { _ in } == ["no", "open", "mail", "own"])
    #expect(shown { $0.declined = false } == ["open", "mail", "own"])
    #expect(shown { $0.unanswered = false } == ["no", "mail", "own"])
    #expect(shown { $0.fromGmail = false } == ["no", "open", "own"])
}

@Test func anEventIsAwaitedUntilItsCalendarArrives() throws {
    let spot = EventSpot(event: "standup", calendar: work.id, account: "one", start: .now)
    var loaded = LoadedCalendars()
    #expect(!loaded.awaits(spot))
    loaded.add(.accounts(["one"]))
    #expect(loaded.awaits(spot))
    loaded.add(.calendars([work], account: "one"))
    #expect(loaded.awaits(spot))
    loaded.add(.events([], calendar: work.id, account: "one"))
    #expect(!loaded.awaits(spot))
    #expect(!loaded.awaits(EventSpot(event: "standup", calendar: "gone", account: "one", start: .now)))
}

@Test func someoneWithoutPrivateAccessChangesOnlyTheOtherEvents() throws {
    let shared = try decode(CalendarListEntry.self, #"{"id":"boss","summary":"Boss","accessRole":"writerWithoutPrivateAccess"}"#)
    #expect(shared.writable && !shared.owned)
    #expect(shared.canEdit(try current()))
    #expect(!shared.canEdit(try current(#","visibility":"private""#)))
    #expect(try decode(CalendarListEntry.self, #"{"id":"mine","summary":"Mine","accessRole":"writer"}"#).canEdit(current(#","visibility":"private""#)))
}

@Test(arguments: [("me@acme.com", true), ("me@gmail.com", false), ("Work", false)])
func onlyAWorkAccountBlocksFocusTime(id: String, blocks: Bool) throws {
    #expect(try decode(CalendarListEntry.self, #"{"id":"\#(id)","summary":"Me","accessRole":"owner","primary":true}"#).blocksTime == blocks)
    #expect(try !decode(CalendarListEntry.self, #"{"id":"\#(id)","summary":"Me","accessRole":"owner"}"#).blocksTime)
}

@Test func aHolidayOnSeveralCalendarsShowsOnce() throws {
    func holiday(_ id: String, _ name: String, _ day: Int, _ extra: String = "") -> String {
        #"{"id":"\#(id)","iCalUID":"\#(id)","summary":"\#(name)","start":{"date":"2026-12-\#(day)"},"end":{"date":"2026-12-\#(day + 1)"}\#(extra)}"#
    }
    let usa = "en.usa#holiday@group.v.calendar.google.com", uk = "en.uk#holiday@group.v.calendar.google.com"
    var loaded = LoadedCalendars()
    let calendars = [("mine", "owner"), ("phone", "reader"), (usa, "reader"), (uk, "reader")]
    let entries = try calendars.map { try decode(CalendarListEntry.self, #"{"id":"\#($0.0)","summary":"\#($0.0)","accessRole":"\#($0.1)"}"#) }
    loaded.add(.calendars(entries))
    let items = [
        [holiday("own", "Christmas Day", 25)], [holiday("apple", "Christmas Day", 25), holiday("party", "Christmas Day", 25, guest)],
        [holiday("us", "Christmas Day", 25)], [holiday("gb", "Christmas Day", 25), holiday("late", "Christmas Day", 28), holiday("boxing", "Boxing Day", 26)],
    ]
    for (entry, items) in zip(entries, items) { loaded.add(.events(try items.map { try item($0, in: entry) }, calendar: entry.id)) }
    #expect(loaded.events(shownIn: ["mine", "phone", usa, uk]).map(\.id) == ["own", "party", "us", "late", "boxing"])
    #expect(loaded.events(shownIn: [uk]).map(\.id) == ["gb", "late", "boxing"])
    #expect(loaded.events(shownIn: ["mine", "phone"]).map(\.id) == ["own", "apple", "party"])
    let alerts = EventAlert.soonest(
        10, of: loaded.events, in: entries, allDay: [usa: [0], uk: [0]], after: at("2026-12-24 12:00", newYork), zone: newYork)
    #expect(alerts.map(\.title) == ["Christmas Day", "Boxing Day", "Christmas Day"])
}
