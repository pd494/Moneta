import Foundation
import Testing

@testable import Moneta

private let now = at("2026-12-28 12:00", newYork)

private func item(_ id: String, _ title: String, _ start: String, _ end: String, _ more: String = "") throws -> Event {
    try decode(Event.self, #"{"id":"\#(id)","summary":"\#(title)","start":\#(timed(start)),"end":\#(timed(end))\#(more.isEmpty ? "" : "," + more)}"#)
}

private let plain = Meanings { _ in true } near: { _ in [] }

private func results(_ text: String, _ events: [Event], todos: [Todo] = [], meanings: Meanings = plain) throws -> SearchResults {
    try #require(SearchIndex(events: events, todos: todos, zone: newYork, now: now, meanings: meanings).results(for: SearchQuery(text)))
}

private func search(_ text: String, _ events: [Event], todos: [Todo] = []) throws -> SearchResults.Matches {
    try results(text, events, todos: todos).exact
}

private func day(_ id: String, _ title: String, _ date: String, _ more: String = "") throws -> Event {
    try item(id, title, "\(date) 09:00", "\(date) 10:00", more)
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

@Test func aTypoStillFindsEventsPlacesGuestsAndTodosFromAnyYear() throws {
    let events = try [
        day("old", "Dentist", "2014-03-05"), day("next", "Dentist", "2027-02-01"),
        day("lunch", "Lunch", "2019-06-01", #""location":"Harbour Kitchen","attendees":[{"email":"priya.shah@example.com"}]"#),
    ]
    for text in ["dentsit", "dentit", "dentisst", "dentixt", "sentist", "dents", "dentsi"] {
        let found = try search(text, events)
        #expect(ids(found.upcoming) == [["next"]], "\(text)")
        #expect(ids(found.earlier) == [["old"]], "\(text)")
    }
    for text in ["lunhc", "lnch", "luch harbor", "kitchne", "pirya"] { #expect(try ids(search(text, events).earlier) == [["lunch"]], "\(text)") }
    #expect(try search("pasport", [], todos: [Todo(title: "Renew passport"), Todo(title: "Pack")]).todos.map(\.title) == ["Renew passport"])
}

@Test func aWordThatIsSpelledRightDoesNotBringLookalikes() throws {
    let events = try [day("lunch", "Lunch", "2027-01-05"), day("launch", "Launch", "2027-01-06"), day("gym", "Gym", "2027-01-07")]
    #expect(try ids(search("lunch", events).upcoming) == [["lunch"]])
    #expect(try ids(search("gmy", events).upcoming) == [["gym"]])
    let noted = try day("sync", "Sync", "2027-01-08", #""description":"Discuss the product launching""#)
    #expect(try ids(search("launching", events + [noted]).upcoming) == [["sync"]])
    for text in ["gem", "room 12", "xy", "zzzzz"] { #expect(try results(text, events).isEmpty, "\(text)") }
}

@Test func anEventWithATypoInItsOwnTitleIsFound() throws {
    let events = try [day("right", "Dentist", "2027-01-05"), day("wrong", "Dentsit appt", "2027-01-06"), day("other", "Dentists", "2027-01-07")]
    let found = try results("dentist", events, meanings: Meanings { $0 != "dentsit" } near: { _ in [] })
    #expect(ids(found.exact.upcoming) == [["right"], ["wrong"], ["other"]])
    let german = try results("essen", [day("meal", "Essen", "2027-01-05"), day("fair", "Messen", "2027-01-06")], meanings: Meanings { _ in false } near: { _ in [] })
    #expect(ids(german.exact.upcoming) == [["meal"], ["fair"]])
}

@Test func anotherWordForTheSameThingIsListedAsSimilar() throws {
    let events = try [
        day("bday", "Mom bday", "2020-05-01"), day("birthday", "Birthday cake", "2027-01-05"), day("flights", "Flights to Oslo", "2018-07-01"),
        day("street", "Tasting", "2027-01-09", #""location":"12 Oak Dr""#), day("visit", "Dr. Lee", "2027-01-08"),
    ]
    let birthday = try results("birthday", events)
    #expect(ids(birthday.exact.upcoming) == [["birthday"]])
    #expect(ids(birthday.similar.earlier) == [["bday"]])
    #expect(try ids(results("plane oslo", events).similar.earlier) == [["flights"]])
    for text in ["doctor", "docto", "doct"] { #expect(try ids(results(text, events).similar.upcoming) == [["visit"]], "\(text)") }
    #expect(try results("workout", [], todos: [Todo(title: "Gym bag")]).similar.todos.map(\.title) == ["Gym bag"])
}

@Test func aRealWordIsOnlyCorrectedWhenNothingMeansTheSame() throws {
    let flight = try day("flight", "Flight to Oslo", "2027-01-05"), plan = try day("plan", "Launch plan", "2027-01-06")
    let found = try results("plane", [flight, plan])
    #expect(found.exact.isEmpty)
    #expect(ids(found.similar.upcoming) == [["flight"]])
    #expect(try ids(results("plane", [plan]).exact.upcoming) == [["plan"]])
    #expect(try ids(results("diner", [day("dinner", "Dinner", "2027-01-05")]).exact.upcoming) == [["dinner"]])
}

@Test func theDeviceSuggestsWordsOnlyWhenNothingElseIsFound() throws {
    let meanings = Meanings { _ in true } near: { $0 == "violin" ? ["cello"] : [] }
    let cello = try day("cello", "Cello", "2016-01-05")
    #expect(try ids(results("violin", [cello], meanings: meanings).similar.earlier) == [["cello"]])
    let both = try results("violin", [cello, day("violin", "Violin", "2027-01-05")], meanings: meanings)
    #expect(ids(both.exact.upcoming) == [["violin"]])
    #expect(both.similar.isEmpty)
}

@Test func theClosestMatchesShowWhenNoEventHasEveryWord() throws {
    let events = try [day("budget", "Sam budget", "2027-01-05"), day("sam", "Sam", "2027-01-06"), day("with", "Dinner with Jo", "2027-01-07")]
    let found = try results("paint with sam about budget", events)
    #expect(found.exact.isEmpty)
    #expect(ids(found.similar.upcoming) == [["budget"]])
    #expect(try results("zzz with", events).isEmpty)
}

@Test func matchesFromTyposAndSimilarWordsAreMarked() throws {
    let events = try [day("d", "Dentist, address", "2027-01-05"), day("v", "Dr. Lee address", "2027-01-06")]
    func marked(_ text: String, _ title: String) throws -> [String] { try results(text, events).query.pieces(of: title).filter(\.matched).map(\.text) }
    #expect(try marked("dentsit", "Dentist, address") == ["Dentist"])
    #expect(try marked("doctor", "Dr. Lee address") == ["Dr"])
}
