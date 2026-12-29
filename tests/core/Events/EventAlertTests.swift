import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, #"{"id":"work","summary":"Work","defaultReminders":[{"method":"popup","minutes":10},{"method":"email","minutes":30}]}"#)
private let monday = at("2027-01-04 08:00", newYork)

private func popups(_ minutes: Int...) -> String {
    #""reminders":{"useDefault":false,"overrides":[\#(minutes.map { #"{"method":"popup","minutes":\#($0)}"# }.joined(separator: ","))]}"#
}

private func event(_ details: String..., id: String = "a", at start: String = "2027-01-04 14:00", calendar: String = "work") throws -> Event {
    let fields = [#""id":"\#(id)","summary":"Sync","calendar":"\#(calendar)""#, #""start":\#(timed(start)),"end":\#(timed(start))"#] + details
    return try decode(Event.self, "{\(fields.joined(separator: ","))}")
}

private func allDay(_ details: String...) throws -> Event {
    let fields = [#""id":"d","summary":"Trip","calendar":"work","start":{"date":"2027-01-06"},"end":{"date":"2027-01-08"}"#] + details
    return try decode(Event.self, "{\(fields.joined(separator: ","))}")
}

private func soonest(_ events: [Event], limit: Int = 60, after now: Date = monday) -> [EventAlert] {
    EventAlert.soonest(limit, of: events, in: [work], after: now, zone: newYork)
}

@Test func anEventWithDefaultRemindersUsesTheCalendarPopups() throws {
    let alerts = soonest([try event(), try event(#""reminders":{"useDefault":true}"#, id: "b")])
    #expect(alerts.map(\.fires) == [at("2027-01-04 13:50", newYork), at("2027-01-04 13:50", newYork)])
    #expect(alerts.map(\.event) == ["a", "b"])
    #expect(alerts[0].body == "In 10 minutes · 2:00 pm")
}

@Test func everyPopupOfAnEventFires() throws {
    let alerts = soonest([try event(popups(0, 30, 30, 1440))])
    #expect(alerts.map(\.body) == ["In 30 minutes · 2:00 pm", "Now · 2:00 pm"])
    #expect(Set(alerts.map(\.id)).count == 2)
}

@Test func mutedDeclinedCancelledHiddenAndEmailedEventsStayQuiet() throws {
    let quiet = [
        try event(popups(), id: "muted"),
        try event(#""attendees":[{"email":"me@example.com","self":true,"responseStatus":"declined"}]"#, id: "declined"),
        try event(#""status":"cancelled""#, id: "cancelled"),
        try event(popups(5), id: "hidden", calendar: "home"),
        try event(#""reminders":{"useDefault":false,"overrides":[{"method":"email","minutes":5}]}"#, id: "emailed"),
        try event(id: "past", at: "2027-01-04 08:05"),
    ]
    #expect(soonest(quiet).isEmpty)
}

@Test func anAllDayEventIgnoresTheCalendarsPopups() throws {
    #expect(soonest([try allDay()]).isEmpty)
}

@Test func anAllDayEventCountsBackFromMidnight() throws {
    let alerts = soonest([try allDay(popups(0, 900, 2880))], after: at("2027-01-03 08:00", newYork))
    #expect(alerts.map(\.fires) == [at("2027-01-04 00:00", newYork), at("2027-01-05 09:00", newYork), at("2027-01-06 00:00", newYork)])
    #expect(alerts.map(\.body) == ["In 2 days, all day", "Tomorrow, all day", "Today, all day"])
}

@Test(arguments: [
    (0, "Now"), (1, "In 1 minute"), (45, "In 45 minutes"), (60, "In 1 hour"), (90, "In 1 hour 30 minutes"), (120, "In 2 hours"),
    (900, "In 15 hours"), (1440, "Tomorrow"), (2880, "In 2 days"), (10080, "In 1 week"), (20160, "In 2 weeks"),
])
func theBodySaysHowFarAheadTheEventIs(_ minutes: Int, _ words: String) throws {
    let start = at("2027-02-04 14:00", newYork)
    let alert = EventAlert(try event(), start: start, fires: start - Double(minutes * 60), zone: newYork)
    #expect(alert.body == "\(words) · 2:00 pm")
}

@Test func theDayTheClocksGoBackHasNoTomorrow() throws {
    let start = at("2027-11-07 23:30", newYork)
    #expect(EventAlert(try event(), start: start, fires: start - 86_400, zone: newYork).body == "In 24 hours · 11:30 pm")
}

@Test func aPlaceShowsItsNameAndALinkDoesNot() throws {
    #expect(soonest([try event(#""location":"Studio B, 12 Main St""#)]).first?.body == "In 10 minutes · 2:00 pm · Studio B")
    #expect(soonest([try event(#""location":"https://zoom.us/j/1""#)]).first?.body == "In 10 minutes · 2:00 pm")
}

@Test func anEmptyTitleSaysSo() throws {
    let untitled = try decode(Event.self, #"{"id":"a","summary":" ","calendar":"work","start":\#(timed("2027-01-04 14:00")),"end":\#(timed("2027-01-04 15:00"))}"#)
    #expect(soonest([untitled]).first?.title == "(No title)")
}

@Test func onlyASecureVideoLinkCanBeJoined() throws {
    #expect(soonest([try event(#""hangoutLink":"https://meet.google.com/abc""#)]).first?.call == URL(string: "https://meet.google.com/abc"))
    #expect(soonest([try event(#""hangoutLink":"tel:123""#)]).first?.call == nil)
}

@Test func theSoonestAlertsWinWhenThereAreTooMany() throws {
    let daily = try event(#""recurrence":["RRULE:FREQ=DAILY"]"#, popups(5), id: "daily", at: "2027-01-01 09:00")
    let early = try event(popups(28_800), id: "early", at: "2027-01-25 09:00")
    let alerts = soonest([daily, early], limit: 3)
    #expect(alerts.map(\.event) == ["daily", "daily", "early"])
    #expect(alerts.map(\.fires) == alerts.map(\.fires).sorted())
    #expect(soonest([daily, early]).count == 60)
}

@Test func aFarEventIsPlannedWhenNothingIsSooner() throws {
    #expect(soonest([try event(id: "far", at: "2027-12-20 09:00")]).count == 1)
}

@Test func aSeriesSkipsItsChangedAndCancelledDays() throws {
    let series = try event(#""recurrence":["RRULE:FREQ=DAILY;COUNT=3"]"#, id: "s")
    let cancelled = try event(#""status":"cancelled","recurringEventId":"s","originalStartTime":\#(timed("2027-01-05 14:00"))"#, id: "s_1", at: "2027-01-05 14:00")
    let moved = try event(#""recurringEventId":"s","originalStartTime":\#(timed("2027-01-06 14:00"))"#, popups(0), id: "s_2", at: "2027-01-06 16:00")
    let alerts = soonest([series, cancelled, moved])
    #expect(alerts.map(\.event) == ["s", "s_2"])
    #expect(alerts.last?.fires == at("2027-01-06 16:00", newYork))
}

@Test func planningAgainGivesTheSameAlertsUntilTheEventChanges() throws {
    let first = soonest([try event()])
    #expect(soonest([try event()], after: monday + 60) == first)
    #expect(soonest([try event(#""location":"Studio B""#)]).map(\.id) == first.map(\.id))
    #expect(soonest([try event(#""location":"Studio B""#)]) != first)
    #expect(try JSONDecoder().decode([EventAlert].self, from: JSONEncoder().encode(first)) == first)
}

@Test func aSnoozedAlertSaysTheTimeLeft() throws {
    let alert = try #require(soonest([try event()]).first)
    let snoozed = alert.snoozed(until: at("2027-01-04 13:56", newYork), zone: newYork)
    #expect(snoozed.body == "In 4 minutes · 2:00 pm")
    #expect(snoozed.snoozed)
    #expect(alert.snoozed(until: at("2027-01-04 14:05", newYork), zone: newYork).body == "Started · 2:00 pm")
}

@Test func anAlertFindsItsEvent() throws {
    let series = try event(#""recurrence":["RRULE:FREQ=DAILY"]"#, id: "s")
    let moved = try event(#""recurringEventId":"s","originalStartTime":\#(timed("2027-01-05 14:00"))"#, id: "s_2", at: "2027-01-05 16:00")
    let single = try event(id: "single", at: "2027-01-04 15:00")
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work]))
    loaded.add(.events([series, single], calendar: "work"))
    let alerts = soonest(loaded.events)
    let found = alerts.prefix(3).map { loaded.event($0, zone: newYork)?.start.instant(in: newYork) }
    #expect(found == [at("2027-01-04 14:00", newYork), at("2027-01-04 15:00", newYork), at("2027-01-05 14:00", newYork)])
    loaded.add(.events([series, moved], calendar: "work"))
    #expect(loaded.event(alerts[2], zone: newYork)?.id == "s_2")
    #expect(loaded.event(alerts[1], zone: newYork) == nil)
}

@Test(arguments: [
    (#""location":"https://zoom.us/j/98765?pwd=Xk2""#, "https://zoom.us/j/98765?pwd=Xk2"),
    (#""location":"Room 4 or https://acme.zoom.us/j/1.""#, "https://acme.zoom.us/j/1"),
    (#""location":"Room 4","description":"Agenda https://docs.google.com/a\nJoin: <a href=\"https://teams.microsoft.com/l/meetup-join/19\">here</a>""#, "https://teams.microsoft.com/l/meetup-join/19"),
    (#""location":"https://zoom.us/j/1","hangoutLink":"https://meet.google.com/abc""#, "https://meet.google.com/abc"),
    (#""location":"https://zoom.us""#, nil),
    (#""location":"Studio B, https://meet.acme.example/jo""#, "https://meet.acme.example/jo"),
    (#""location":"https://maps.app.goo.gl/abc""#, nil),
    (#""description":"https://notzoom.us/j/1 http://zoom.us/j/1""#, nil),
])
func aCallLinkIsFoundInThePlaceAndTheNotes(_ details: String, _ link: String?) throws {
    #expect(try event(details).callLink?.absoluteString == link)
}

@Test func theClockFollowsTheTwentyFourHourSetting() {
    let afternoon = at("2027-01-04 14:05", newYork), midnight = at("2027-01-04 00:00", newYork)
    let british = Locale(identifier: "en_GB"), american = Locale(identifier: "en_US")
    #expect([afternoon, midnight].map { $0.clock(in: newYork, locale: british) } == ["14:05", "0:00"])
    #expect([afternoon, midnight].map { $0.clock(in: newYork, locale: american) } == ["2:05 pm", "12:00 am"])
    #expect([afternoon, midnight].map { $0.clock(in: newYork, locale: british, short: true) } == ["14:05", "0:00"])
    #expect([afternoon, midnight].map { $0.clock(in: newYork, locale: american, short: true) } == ["2:05 pm", "12 am"])
}

@Test func anAllDayEventUsesTheAlertsOfItsCalendar() throws {
    let alerts = EventAlert.soonest(
        60, of: [try allDay(), try allDay(popups()).renamed("muted")], in: [work], allDay: ["work": [420, -540]], after: at("2027-01-04 08:00", newYork), zone: newYork)
    #expect(alerts.map(\.fires) == [at("2027-01-05 17:00", newYork), at("2027-01-06 09:00", newYork)])
    #expect(alerts.map(\.body) == ["Tomorrow, all day", "Today, all day"])
}

@Test func anAlertLaterTodayStillFiresForAnAllDayEvent() throws {
    let alerts = EventAlert.soonest(60, of: [try allDay()], in: [work], allDay: ["work": [-540]], after: at("2027-01-06 08:00", newYork), zone: newYork)
    #expect(alerts.map(\.fires) == [at("2027-01-06 09:00", newYork)])
}

@Test func unansweredInvitationsStayQuietWhenOnlyAnsweredOnesAlert() throws {
    func invited(_ answer: String) throws -> Event {
        try event(#""attendees":[{"email":"me@example.com","self":true,"responseStatus":"\#(answer)"}]"#, id: answer)
    }
    let events = [try event(), try invited("needsAction"), try invited("tentative"), try invited("accepted")]
    let alerts = EventAlert.soonest(60, of: events, in: [work], answeredOnly: true, after: monday, zone: newYork)
    #expect(Set(alerts.map(\.event)) == ["a", "tentative", "accepted"])
    #expect(soonest(events).count == 4)
}

private extension Event {
    func renamed(_ id: String) -> Event {
        var event = self
        event.id = id
        return event
    }
}
