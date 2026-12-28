import Foundation
import Testing

@testable import Moneta

private let now = at("2026-12-28 12:00", newYork)

private func item(_ id: String, _ title: String, _ start: String, _ end: String, _ more: String = "") throws -> Event {
    try decode(Event.self, #"{"id":"\#(id)","summary":"\#(title)","start":\#(timed(start)),"end":\#(timed(end))\#(more.isEmpty ? "" : "," + more)}"#)
}

private func search(_ text: String, _ events: [Event], todos: [Todo] = []) throws -> SearchResults {
    try #require(SearchIndex(events: events, todos: todos, zone: newYork, now: now).results(for: SearchQuery(text)))
}

private func ids(_ days: [SearchResults.Day]) -> [[String]] { days.map { $0.hits.map(\.event.id) } }

@Test func searchReadsTitlePlaceNotesAndGuestsAndNeedsEveryWord() throws {
    let review = try item("r", "Café review", "2027-01-05 09:00", "2027-01-05 10:00", #"""
        "location":"Studio B","description":"<p>Bring the <b>budget</b></p>",
        "attendees":[{"email":"me@example.com","displayName":"Dana","self":true},{"email":"sam.lee@example.com","displayName":"Zoë Lee"}]
        """#)
    for text in ["cafe", "CAFÉ rev", "studio", "budget", "zoe", "sam.lee@", "review zoe budget", "  review  "] {
        #expect(try ids(search(text, [review]).upcoming) == [["r"]], "\(text)")
    }
    for text in ["cafe tennis", "dana", "<b>", "", "   "] { #expect(try search(text, [review]).isEmpty, "\(text)") }
}

@Test func theNearestDaysComeFirstAndPastDaysFollow() throws {
    let events = try [
        item("far", "Sync", "2027-03-01 09:00", "2027-03-01 10:00"), item("old", "Sync", "2026-10-01 09:00", "2026-10-01 10:00"),
        item("now", "Sync", "2026-12-28 11:30", "2026-12-28 12:30"), item("morning", "Sync", "2026-12-28 08:00", "2026-12-28 09:00"),
        item("soon", "Sync", "2026-12-29 09:00", "2026-12-29 10:00"), item("trip", "Sync trip", "2026-12-26 09:00", "2026-12-30 10:00"),
    ]
    let found = try search("sync", events)
    #expect(ids(found.upcoming) == [["trip", "now"], ["soon"], ["far"]])
    #expect(found.upcoming[0].date == at("2026-12-28", newYork))
    #expect(ids(found.earlier) == [["morning"], ["old"]])
}

@Test func aTitleThatStartsWithTheSearchComesFirstInItsGroup() throws {
    let events = try [
        item("inside", "Design sync", "2027-01-05 09:00", "2027-01-05 10:00"), item("start", "Sync with Jo", "2027-01-05 15:00", "2027-01-05 16:00"),
    ]
    #expect(try ids(search("sync", events).upcoming) == [["start", "inside"]])
    let todos = [Todo(title: "Plan sync"), Todo(title: "Sync notes")]
    #expect(try search("sync", [], todos: todos).todos.map(\.title) == ["Sync notes", "Plan sync"])
}

@Test func aSeriesShowsItsNextOccurrenceOnce() throws {
    let weekly = try item("w", "Standup", "2026-01-05 09:00", "2026-01-05 09:30", #""recurrence":["RRULE:FREQ=WEEKLY"]"#)
    let found = try search("stand", [weekly])
    #expect(ids(found.upcoming) == [["w_20270104T140000Z"]])
    #expect(found.earlier.isEmpty)
    let moved = try item("w_20270104T140000Z", "Standup", "2027-01-06 13:00", "2027-01-06 13:30", #"""
        "recurringEventId":"w","originalStartTime":\#(timed("2027-01-04 09:00"))
        """#)
    #expect(try ids(search("stand", [weekly, moved]).upcoming) == [["w_20270104T140000Z"]])
    #expect(try search("stand", [weekly, moved]).upcoming[0].date == at("2027-01-06", newYork))
}

@Test func aSeriesThatEndedShowsItsLastOccurrence() throws {
    let ended = try item("w", "Standup", "2019-01-07 09:00", "2019-01-07 09:30", #""recurrence":["RRULE:FREQ=WEEKLY;COUNT=3"]"#)
    #expect(try ids(search("stand", [ended]).earlier) == [["w_20190121T140000Z"]])
}

@Test func aRareSeriesAndOneThatHasNotStartedAreFound() throws {
    let yearly = try item("y", "Renewal", "2020-12-01 09:00", "2020-12-01 10:00", #""recurrence":["RRULE:FREQ=YEARLY"]"#)
    let later = try item("l", "Renewal", "2031-06-01 09:00", "2031-06-01 10:00", #""recurrence":["RRULE:FREQ=DAILY"]"#)
    #expect(try search("renewal", [yearly, later]).upcoming.map(\.date) == [at("2027-12-01", newYork), at("2031-06-01", newYork)])
}

@Test func aHitSaysWhereTheSearchWasFound() throws {
    let review = try item("r", "Review", "2027-01-05 09:00", "2027-01-05 10:00", #"""
        "location":"Studio B","description":"Agenda\nPlease all remember to bring the signed budget today","attendees":[{"email":"sam@example.com","displayName":"Sam Lee"}]
        """#)
    #expect(try search("review", [review]).upcoming[0].hits[0].detail == "Studio B")
    #expect(try search("review lee", [review]).upcoming[0].hits[0].detail == "Sam Lee")
    #expect(try search("budget", [review]).upcoming[0].hits[0].detail == "\u{2026}bring the signed budget today")
}

@Test func matchedTextIsMarkedInTheOriginalSpelling() {
    func marked(_ query: String, _ text: String) -> [String] { SearchQuery(query).pieces(of: text).map { $0.matched ? "[\($0.text)]" : $0.text } }
    #expect(marked("cafe re", "Café review, café") == ["[Café]", " ", "[re]", "view, ", "[café]"])
    #expect(marked("team teams", "Teams") == ["[Teams]"])
    #expect(marked("x", "Lunch") == ["Lunch"])
    #expect(marked("x", "") == [])
}
