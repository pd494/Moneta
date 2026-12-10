import Foundation
import Testing

@testable import Moneta

func item(_ id: String, _ start: String, _ end: String, attendees: String = "[]") throws -> Event {
    try decode(Event.self, #"{"id":"\#(id)","start":\#(start),"end":\#(end),"attendees":\#(attendees)}"#)
}

func allDay(_ day: String) -> String { #"{"date":"\#(day)"}"# }

func calendar(_ zone: TimeZone, weekStart: Int = 0) -> Calendar {
    var calendar = Calendar.gregorian(zone)
    calendar.firstWeekday = weekStart + 1
    return calendar
}

func shown(_ events: [Event], _ view: AgendaView, _ day: String, _ zone: TimeZone = losAngeles, showDeclined: Bool = false) -> [[String]] {
    let calendar = calendar(zone)
    let days = view.days(around: at(day, zone), in: calendar)
    return bucket(events, into: days, calendar, showDeclined: showDeclined).map { $0.events.map(\.id) }
}

@Test func aTimedEventAcrossMidnightShowsOnBothDays() throws {
    let night = try item("night", timed("2035-03-01 22:00", losAngeles), timed("2035-03-02 02:00", losAngeles))
    #expect(shown([night], .threeDay, "2035-03-01") == [["night"], ["night"], []])
}

@Test func anEventEndingAtMidnightDoesNotShowOnTheNextDay() throws {
    let evening = try item("evening", timed("2035-03-01 20:00", losAngeles), timed("2035-03-02 00:00", losAngeles))
    #expect(shown([evening], .threeDay, "2035-03-01") == [["evening"], [], []])
}

@Test func anEventOfZeroLengthShowsOnlyOnTheDayItStartsAtMidnight() throws {
    let instant = try item("instant", timed("2035-03-02 00:00", losAngeles), timed("2035-03-02 00:00", losAngeles))
    #expect(shown([instant], .threeDay, "2035-03-01") == [[], ["instant"], []])
}

@Test func aMultiDayAllDayEventCoversEveryDayUpToItsExclusiveEnd() throws {
    let trip = try item("trip", allDay("2035-03-01"), allDay("2035-03-04"))
    #expect(shown([trip], .threeDay, "2035-03-03") == [["trip"], [], []])
    #expect(shown([trip], .threeDay, "2035-03-02") == [["trip"], ["trip"], []])
    #expect(shown([trip], .threeDay, "2035-02-28") == [[], ["trip"], ["trip"]])
}

@Test func anAllDayEventStaysOnItsDateInEveryZone() throws {
    let holiday = try item("holiday", allDay("2035-03-05"), allDay("2035-03-06"))
    for zone in [losAngeles, TimeZone(identifier: "Asia/Tokyo")!, TimeZone(identifier: "Pacific/Kiritimati")!] {
        #expect(shown([holiday], .threeDay, "2035-03-04", zone) == [[], ["holiday"], []])
    }
}

@Test func aTimedEventMovesToTheDayItFallsOnInTheViewZone() throws {
    let call = try item("call", timed("2035-03-05 20:00", losAngeles), timed("2035-03-05 21:00", losAngeles))
    #expect(shown([call], .threeDay, "2035-03-05", losAngeles) == [["call"], [], []])
    #expect(shown([call], .threeDay, "2035-03-05", TimeZone(identifier: "Asia/Tokyo")!) == [[], ["call"], []])
    #expect(shown([call], .threeDay, "2035-03-06", TimeZone(identifier: "Asia/Tokyo")!) == [["call"], [], []])
}

@Test func theSpringForwardDayHas23HoursAndAnAllDayEventOfItShowsOnlyThere() throws {
    let day = try item("day", timed("2027-03-14 00:00", losAngeles), timed("2027-03-15 00:00", losAngeles))
    let late = try item("late", timed("2027-03-13 23:00", losAngeles), timed("2027-03-14 04:00", losAngeles))
    #expect(shown([day, late], .threeDay, "2027-03-13") == [["late"], ["late", "day"], []])
    let days = AgendaView.threeDay.days(around: at("2027-03-13", losAngeles), in: calendar(losAngeles))
    #expect(days[2].timeIntervalSince(days[1]) == 23 * 3600)
}

@Test func theFallBackDayHas25Hours() throws {
    let day = try item("day", timed("2027-11-07 00:00", losAngeles), timed("2027-11-08 00:00", losAngeles))
    let repeated = try item("repeated", "{\"dateTime\":\"2027-11-07T01:30:00-07:00\"}", "{\"dateTime\":\"2027-11-07T01:30:00-08:00\"}")
    #expect(shown([day, repeated], .threeDay, "2027-11-06") == [[], ["day", "repeated"], []])
    let days = AgendaView.threeDay.days(around: at("2027-11-06", losAngeles), in: calendar(losAngeles))
    #expect(days[2].timeIntervalSince(days[1]) == 25 * 3600)
}

@Test func allDayEventsComeFirstThenTimedEventsByStart() throws {
    let late = try item("late", timed("2035-03-05 15:00", losAngeles), timed("2035-03-05 16:00", losAngeles))
    let early = try item("early", timed("2035-03-05 01:00", losAngeles), timed("2035-03-05 02:00", losAngeles))
    let whole = try item("whole", allDay("2035-03-05"), allDay("2035-03-06"))
    #expect(shown([late, whole, early], .day, "2035-03-05") == [["whole", "early", "late"]])
}

@Test func aTimedEventOf24HoursOrMoreSortsWithTheAllDayEvents() throws {
    let early = try item("early", timed("2035-03-05 01:00", losAngeles), timed("2035-03-05 02:00", losAngeles))
    let day = try item("day", timed("2035-03-05 12:00", losAngeles), timed("2035-03-06 12:00", losAngeles))
    let almost = try item("almost", timed("2035-03-05 00:30", losAngeles), timed("2035-03-06 00:29", losAngeles))
    let whole = try item("whole", allDay("2035-03-05"), allDay("2035-03-06"))
    #expect(shown([almost, early, day, whole], .day, "2035-03-05") == [["whole", "day", "almost", "early"]])
}

@Test func aDayEncodesAsItsDateInTheViewZone() throws {
    let call = try item("call", timed("2035-03-05 20:00", losAngeles), timed("2035-03-05 21:00", losAngeles))
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    let days = AgendaView.threeDay.days(around: at("2035-03-06", tokyo), in: calendar(tokyo))
    let encoded = try JSONEncoder().encode(bucket([call], into: days, calendar(tokyo), showDeclined: false))
    let starts = try JSONDecoder().decode([[String: JSON]].self, from: encoded).map { $0["date"]?.string }
    #expect(starts == ["2035-03-06", "2035-03-07", "2035-03-08"])
}

@Test func declinedEventsAreHiddenUnlessAsked() throws {
    let declined = try item(
        "no", timed("2035-03-05 09:00", losAngeles), timed("2035-03-05 10:00", losAngeles),
        attendees: #"[{"email":"me@example.com","self":true,"responseStatus":"declined"}]"#)
    let other = try item(
        "other", timed("2035-03-05 09:30", losAngeles), timed("2035-03-05 10:00", losAngeles),
        attendees: #"[{"email":"you@example.com","responseStatus":"declined"},{"email":"me@example.com","self":true,"responseStatus":"accepted"}]"#)
    #expect(shown([declined, other], .day, "2035-03-05") == [["other"]])
    #expect(shown([declined, other], .day, "2035-03-05", showDeclined: true) == [["no", "other"]])
}

@Test(arguments: [(0, "2035-03-04"), (1, "2035-03-05"), (6, "2035-03-03")])
func aWeekStartsOnTheWeekStartSetting(weekStart: Int, first: String) {
    let days = AgendaView.week.days(around: at("2035-03-07", losAngeles), in: calendar(losAngeles, weekStart: weekStart))
    #expect(days.count == 7)
    #expect(days[0] == at(first, losAngeles))
}

@Test(arguments: [(0, "2027-01-31", 35), (1, "2027-02-01", 28), (6, "2027-01-30", 35)])
func aMonthShowsTheWholeWeeksThatCoverIt(weekStart: Int, first: String, count: Int) {
    let days = AgendaView.month.days(around: at("2027-02-10", losAngeles), in: calendar(losAngeles, weekStart: weekStart))
    #expect(days.count == count)
    #expect(days[0] == at(first, losAngeles))
}

@Test func aMonthAcrossDSTHasMidnightAtEveryDayStart() {
    let zone = losAngeles
    let days = AgendaView.month.days(around: at("2027-03-10", zone), in: calendar(zone))
    for day in days { #expect(Calendar.gregorian(zone).dateComponents([.hour, .minute], from: day) == DateComponents(hour: 0, minute: 0)) }
}

@Test func dayAndThreeDayViewsStartOnTheGivenDay() {
    #expect(AgendaView.day.days(around: at("2035-03-05 15:00", losAngeles), in: calendar(losAngeles)) == [at("2035-03-05", losAngeles)])
    #expect(AgendaView.threeDay.days(around: at("2035-03-05 15:00", losAngeles), in: calendar(losAngeles)).count == 3)
}
