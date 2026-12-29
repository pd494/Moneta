import Foundation
import Testing

@testable import Moneta

private let monday = at("2026-12-28 15:00", newYork)

private func times(_ start: String, _ end: String, allDay: Bool = false) -> EventSentence.Times {
    EventSentence.Times(start: at(start, newYork), end: at(end, newYork), allDay: allDay)
}

private let card = times("2027-01-07 14:00", "2027-01-07 14:45")
private let wholeDay = times("2027-01-07", "2027-01-08", allDay: true)

private func finder(_ phrase: String, _ start: String, to end: String? = nil, allDay: Bool = false) -> Due.Finder {
    { text, _, _ in
        text.range(of: phrase).map { FoundDate(range: $0, start: at(start, newYork), end: end.map { at($0, newYork) }, allDay: allDay) }
    }
}

private func contact(_ name: String, _ email: String) -> Contact { Contact(person: email, name: name, email: email, photo: nil) }

private let sam = contact("Sam Lee", "sam@example.com")
private let priya = contact("Priya Patel", "priya@example.com")

private func read(
    _ text: String, card: EventSentence.Times = card, _ find: @escaping Due.Finder = { _, _, _ in nil }, contacts: [Contact] = [sam, priya],
    loaded: LoadedCalendars = LoadedCalendars(), names: [String] = []
) async -> EventSentence? {
    await EventSentenceReader(loaded, contacts: contacts, findDate: find, findNames: { _ in names }).read(text, card: card, in: newYork, now: monday)
}

@Test func aSentenceBecomesATitleATimeAndAnOfferedGuest() async throws {
    let found = try #require(await read("Lunch with Sam Friday at noon", finder("Friday at noon", "2027-01-01 12:00")))
    #expect(found.title == "Lunch with Sam")
    #expect(found.times == times("2027-01-01 12:00", "2027-01-01 12:45"))
    #expect(found.people == [sam])
    #expect(found.rule == nil && found.place == nil)
    #expect(await read(found.title) == found.used)
}

@Test func aSentenceInTheAppReadsItsDateWithTheSystemDetector() async throws {
    let reader = EventSentenceReader(LoadedCalendars(), contacts: [sam])
    let found = try #require(await reader.read("Lunch with Sam March 9 2037 at noon", card: card, in: newYork))
    #expect(found.title == "Lunch with Sam")
    #expect(found.times == times("2037-03-09 12:00", "2037-03-09 12:45"))
}

@Test func plainTextOffersNothing() async {
    for text in ["", "Lunch", "Write the weekly report", "Look at Q3 numbers", "Arrive at noon-ish cafe", "Lunch with Alex", "with", "at"] {
        #expect(await read(text) == nil, "\(text)")
    }
}

@Test func aTimeWithoutADayStaysOnTheDayOfTheCard() async {
    let noon = finder("at noon", "2026-12-29 12:00")
    #expect(await read("Lunch at noon", noon)?.times == times("2027-01-07 12:00", "2027-01-07 12:45"))
    let today = times("2026-12-28 16:00", "2026-12-28 17:00")
    #expect(await read("Lunch noon", card: today, noon)?.times == times("2026-12-29 12:00", "2026-12-29 13:00"))
    #expect(await read("Dinner tonight", finder("tonight", "2026-12-28 19:00"))?.times?.start == at("2026-12-28 19:00", newYork))
}

@Test func aDayWithoutATimeKeepsTheTimeOfTheCard() async {
    let friday = finder("Friday", "2027-01-01", allDay: true)
    #expect(await read("Dentist Friday", friday)?.times == times("2027-01-01 14:00", "2027-01-01 14:45"))
    #expect(await read("Offsite Friday", card: wholeDay, friday)?.times == times("2027-01-01", "2027-01-02", allDay: true))
    #expect(await read("Offsite Friday for 2h", card: wholeDay, friday)?.times == times("2027-01-01 09:00", "2027-01-01 11:00"))
}

@Test func rangesAndLengthsSetTheEnd() async {
    let trip = finder("from Jan 20 to Jan 22", "2027-01-20", to: "2027-01-22", allDay: true)
    #expect(await read("Trip from Jan 20 to Jan 22", trip)?.times == times("2027-01-20", "2027-01-23", allDay: true))
    let call = finder("Friday from 12 to 1", "2027-01-01 12:00", to: "2027-01-01 13:00")
    #expect(await read("Lunch Friday 12-1", call)?.times == times("2027-01-01 12:00", "2027-01-01 13:00"))
    #expect(await read("Yoga for 90 min")?.times == times("2027-01-07 14:00", "2027-01-07 15:30"))
    #expect(await read("Lunch at noon", card: wholeDay, finder("at noon", "2026-12-29 12:00"))?.times == times("2027-01-07 12:00", "2027-01-07 13:00"))
}

@Test func aRepeatStartsOnItsFirstDayFromTheCard() async {
    let gym = await read("Gym every tuesday")
    #expect(gym?.title == "Gym")
    #expect(gym?.rule == "RRULE:FREQ=WEEKLY;BYDAY=TU")
    #expect(gym?.times == times("2027-01-12 14:00", "2027-01-12 14:45"))
    #expect(await read("Gym every thursday")?.times == card)
}

@Test func theLastFridayOfEveryMonthStartsOnTheNextOne() async {
    let dinner = await read("Dinner every month on the last friday", card: times("2026-12-28 16:00", "2026-12-28 17:00"))
    #expect(dinner?.title == "Dinner")
    #expect(dinner?.rule == "RRULE:FREQ=MONTHLY;BYDAY=-1FR")
    #expect(dinner?.times == times("2027-01-29 16:00", "2027-01-29 17:00"))
}

@Test func wordsThatAreNotUsedKeepTheirSpelling() async {
    let friday = finder("Friday at 2pm", "2027-01-01 14:00")
    #expect(await read("Review 3-4 options Friday at 2pm", friday)?.title == "Review 3-4 options")
    #expect(await read("Plan noon menu Friday at 2pm", friday)?.title == "Plan noon menu")
}

private func calendar(_ events: Event...) -> LoadedCalendars {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([try! decode(CalendarListEntry.self, #"{"id":"c","summary":"Mine"}"#)]))
    loaded.add(.events(events, calendar: "c"))
    return loaded
}

@Test func aPlaceIsReadAfterAt() async throws {
    let cases = [
        ("Coffee at Blue Bottle", "Coffee", "Blue Bottle"), ("Coffee at Blue Bottle with Sam", "Coffee with Sam", "Blue Bottle"),
        ("Coffee @ The Mill", "Coffee", "The Mill"), ("at Blue Bottle", "", "Blue Bottle"),
    ]
    for (text, title, place) in cases {
        let found = await read(text)
        #expect(found?.title == title, "\(text)")
        #expect(found?.place == place, "\(text)")
        #expect(found?.times == nil)
    }
    let loaded = calendar(try decode(Event.self, #"""
        {"id":"x","location":"Café Rio, 12 Main St","start":\#(timed("2026-12-01 09:00")),"end":\#(timed("2026-12-01 10:00"))}
        """#))
    #expect(await read("Lunch at cafe rio", loaded: loaded)?.place == "Café Rio, 12 Main St")
}

@Test func onlyANameThatMatchesOneContactIsOffered() async {
    #expect(await read("Sync with sam and Priya about hiring")?.people == [sam, priya])
    #expect(await read("Sync with Sam", contacts: [sam, contact("Sam Smith", "smith@example.com")]) == nil)
    #expect(await read("Sync with Sam Smith", contacts: [sam, contact("Sam Smith", "smith@example.com")])?.people.map(\.email) == ["smith@example.com"])
    #expect(await read("Call Priya", names: ["Priya"])?.people == [priya])
    #expect(await read("Call Priya with Priya", names: ["Priya"])?.people == [priya])
}

@Test func pastGuestsAreKnownPeople() async throws {
    let loaded = calendar(try decode(Event.self, #"""
        {"id":"x","start":\#(timed("2026-12-01 09:00")),"end":\#(timed("2026-12-01 10:00")),
        "attendees":[{"email":"me@example.com","displayName":"Dana","self":true},{"email":"Zoe@example.com","displayName":"Zoë Müller"}]}
        """#))
    #expect(await read("Lunch with zoe", contacts: [], loaded: loaded)?.people.map(\.email) == ["zoe@example.com"])
    #expect(await read("Lunch with Dana", contacts: [], loaded: loaded) == nil)
}

private func words(_ found: EventSentence?) -> [String] { found.map { read in read.phrases.map { String(read.text[$0]) } } ?? [] }

@Test func theUsedWordsAreMarkedWhereTheyWereTyped() async {
    let friday = finder("Friday at noon", "2027-01-01 12:00"), noon = finder("at noon", "2026-12-29 12:00")
    #expect(words(await read("Lunch with Sam Friday at noon at Blue Bottle", friday)) == ["Friday at noon", "at Blue Bottle"])
    #expect(words(await read("Lunch at noon at Blue Bottle", noon)) == ["at noon", "at Blue Bottle"])
    #expect(words(await read("Friday at noon, lunch with Sam", friday)) == ["Friday at noon"])
    #expect(words(await read("Gym every tuesday for 30m")) == ["every tuesday for 30m"])
    #expect(words(await read("Lunch with Sam")) == [])
}

@Test func plainWordsStayInTheTitle() async {
    let friday = finder("Friday", "2027-01-01", allDay: true)
    func read(_ text: String, plain: String...) async -> EventSentence? {
        await EventSentenceReader(LoadedCalendars(), contacts: [], findDate: friday, findNames: { _ in [] }).read(text, plain: plain, card: card, in: newYork, now: monday)
    }
    #expect(await read("Friday review", plain: "Friday") == nil)
    let place = await read("Coffee at Blue Bottle Friday, with Jo", plain: "Friday")
    #expect(place?.title == "Coffee Friday, with Jo" && place?.place == "Blue Bottle" && place?.times == nil)
    #expect(words(place) == ["at Blue Bottle"])
    let day = await read("Coffee at Blue Bottle Friday", plain: "at Blue Bottle")
    #expect(day?.title == "Coffee at Blue Bottle" && day?.place == nil && day?.times?.start == at("2027-01-01 14:00", newYork))
}

@Test func aToDoMarksItsWordsToo() async throws {
    let lists = [TodoList(id: "w", name: "Work", orderKey: "")]
    let all = try await TodoSentence("Water plants every day for 10m !high @work", lists: lists, in: newYork, now: monday)
    #expect(all.phrases.map { String(all.text[$0]) } == ["@work", "!high", "every day for 10m"])
    #expect(all.namesList)
    let clock = try await TodoSentence("Standup @5pm", lists: lists, in: newYork, now: monday)
    #expect(!clock.namesList)
    let some = try await TodoSentence("Water plants every day for 10m", plain: ["every day for 10m"], lists: lists, in: newYork, now: monday)
    #expect(some.phrases.isEmpty && some.todo.title == some.text && some.todo.repeat == nil && some.todo.estimateMinutes == nil)
}

@Test func aBirthdayIsAWholeDayEveryYear() async {
    let may = finder("May 4", "2027-05-04", allDay: true)
    let jo = await read("Jo's birthday May 4", may, names: ["Sam Lee"])
    #expect(jo?.title == "Jo's birthday")
    #expect(jo?.times == times("2027-05-04", "2027-05-05", allDay: true))
    #expect(jo?.rule == "RRULE:FREQ=YEARLY")
    #expect(jo?.people == [])
    #expect(await read("Jo's birthday party May 4", may)?.rule == nil)
    #expect(await read("Jo's birthday May 4 at 2pm", finder("May 4 at 2pm", "2027-05-04 14:00"))?.rule == nil)
}
