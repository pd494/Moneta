import Foundation
import Testing

@testable import Moneta

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
private let kiritimati = TimeZone(identifier: "Pacific/Kiritimati")!
private let pagoPago = TimeZone(identifier: "Pacific/Pago_Pago")!
private let lordHowe = TimeZone(identifier: "Australia/Lord_Howe")!

private let zoneLock = NSLock()

let systemZone = zoneLock.withLock { NSTimeZone.default }

@discardableResult
func inZone<T>(_ zone: TimeZone, _ body: () throws -> T) rethrows -> T {
    zoneLock.lock()
    defer { zoneLock.unlock() }
    let previous = NSTimeZone.default
    NSTimeZone.default = zone
    defer { NSTimeZone.default = previous }
    return try body()
}

private func parse(_ text: String, in zone: TimeZone = newYork, now: Date = .now) throws -> Todo {
    try inZone(zone) { try Todo(parsing: text, lists: lists, now: now) }
}

private func capture(_ text: String, as kind: Capture.Kind? = nil, in zone: TimeZone = newYork) throws -> Capture {
    try inZone(zone) { try Capture(parsing: text, lists: lists, as: kind) }
}

private func edit(_ text: String, as kind: Capture.Kind? = nil, in zone: TimeZone = newYork) throws -> EventEdit {
    try inZone(zone) { try Capture(parsing: text, lists: lists, as: kind).event }
}

private func newYorkToday(at hour: Int, _ minute: Int = 0) -> Date {
    Calendar.gregorian(newYork).date(bySettingHour: hour, minute: minute, second: 0, of: .now)!
}

private func contact(_ name: String?, _ email: String, person: String? = nil) -> Contact {
    Contact(person: person ?? email, name: name, email: email, photo: nil)
}

@Test func captureReadsEveryFieldInTheGivenZone() throws {
    let text = "meeting with Sam on March 9 2037 at 2pm for 30m every week @work !high"
    for zone in [newYork, tokyo, kiritimati, pagoPago] {
        let todo = try parse(text, in: zone)
        #expect(todo.title == "meeting with Sam")
        #expect(todo.due?.date == at("2037-03-09 14:00", zone))
        #expect(todo.estimateMinutes == 30)
        #expect(todo.repeat?.rule == "FREQ=WEEKLY")
        #expect(todo.listId == "w1")
        #expect(todo.priority == .high)
    }
}

@Test func aLineWithATimeIsAnEventAndOtherLinesAreTodos() throws {
    let timed = try capture("lunch March 9 2037 at noon")
    let dated = try capture("renew passport March 9 2037")
    let plain = try capture("buy milk")
    #expect(timed.kind == .event)
    #expect(dated.kind == .todo)
    #expect(plain.kind == .todo)
}

@Test func aChosenKindBeatsTheLine() throws {
    #expect(try capture("lunch March 9 2037 at noon", as: .todo).kind == .todo)
    #expect(try capture("renew passport March 9 2037", as: .event).kind == .event)
    #expect(try edit("renew passport March 9 2037", as: .event).allDay == true)
    #expect(throws: HTTPError.self) { try capture("buy milk", as: .event) }
}

@Test func anEventCarriesTheParsedFields() throws {
    let sync = try edit("sync March 9 2037 at 2pm for 45m every 2 weeks", in: tokyo)
    #expect(sync.title == "sync")
    #expect(sync.start == at("2037-03-09 14:00", tokyo))
    #expect(sync.length == 45)
    #expect(sync.allDay == nil)
    #expect(sync.startZone == tokyo)
    #expect(sync.recurrence == ["RRULE:FREQ=WEEKLY;INTERVAL=2"])
}

@Test func anAllDayEventStartsOnTheSameDayInTheCaptureZone() throws {
    for zone in [newYork, tokyo, kiritimati, pagoPago] {
        let start = try #require(edit("conference March 9 2037", as: .event, in: zone).start)
        let day = Calendar.gregorian(zone).dateComponents([.year, .month, .day, .hour], from: start)
        #expect(day == DateComponents(year: 2037, month: 3, day: 9, hour: 0))
    }
}

@Test func tomorrowMeansTomorrowInTheCaptureZone() throws {
    for zone in [kiritimati, tokyo, newYork, pagoPago, lordHowe] {
        let calendar = Calendar.gregorian(zone)
        let todo = try parse("call tomorrow at 9am", in: zone)
        let tomorrow = calendar.adding(days: 1, to: calendar.startOfDay(for: .now))
        #expect(todo.due?.date == calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow))
    }
}

@Test func aNineAmLineKeepsItsWallClockOnDaylightSavingDays() throws {
    let spring = try parse("run March 8 2037 9am to 5pm")
    #expect(spring.due?.date == at("2037-03-08 09:00", newYork))
    #expect(spring.estimateMinutes == 480)
    let fall = try parse("run November 1 2037 9am to 5pm")
    #expect(fall.due?.date == at("2037-11-01 09:00", newYork))
    #expect(fall.estimateMinutes == 480)
    let half = try parse("run April 5 2037 9am", in: lordHowe)
    #expect(half.due?.date == at("2037-04-05 09:00", lordHowe))
}

@Test func aTimeThatDoesNotExistMovesForwardAndARepeatedTimeIsTheFirstOne() throws {
    let gap = try #require(parse("party March 8 2037 at 2:30am").due?.date)
    #expect(Calendar.gregorian(newYork).dateComponents([.hour, .minute], from: gap) == DateComponents(hour: 3, minute: 30))
    let repeated = try #require(parse("party November 1 2037 at 1:30am").due?.date)
    #expect(repeated == at("2037-11-01 01:30", newYork))
}

@Test func twelveAmStartsTheDayAndMidnightEndsIt() throws {
    let todo = try parse("pay bills March 9 2037 at 12am")
    #expect(todo.title == "pay bills")
    #expect(todo.due?.date == at("2037-03-09 00:00", newYork))
    let midnight = try parse("pay bills March 9 2037 at midnight")
    #expect(midnight.due?.date == at("2037-03-10 00:00", newYork))
    let night = try parse("pay bills March 9 2037 11:59pm for 2m")
    #expect(night.due?.date == at("2037-03-09 23:59", newYork))
    #expect(night.estimateMinutes == 2)
}

@Test func aTimeRangeSetsTheLength() throws {
    let todo = try parse("standup March 9 2037 from 9:30am to 10:15am")
    #expect(todo.title == "standup")
    #expect(todo.due?.date == at("2037-03-09 09:30", newYork))
    #expect(todo.estimateMinutes == 45)
}

@Test func aLineWithoutATimeIsADayTodo() throws {
    for zone in [newYork, kiritimati, pagoPago] {
        let todo = try parse("book flights March 9 2037", in: zone)
        #expect(todo.title == "book flights")
        guard case .day(let day)? = todo.due else { Issue.record("expected a day"); return }
        #expect(Calendar.gregorian(zone).dateComponents([.year, .month, .day, .hour], from: day) == DateComponents(year: 2037, month: 3, day: 9, hour: 0))
    }
    #expect(try parse("buy milk").due == nil)
}

@Test func aRepeatingDayKeepsItsDayInEveryZone() throws {
    for zone in [newYork, tokyo, kiritimati, pagoPago] {
        let todo = try parse("conference June 1 2037 every year", in: zone)
        guard case .day(let day)? = todo.due else { Issue.record("expected a day"); return }
        #expect(Calendar.gregorian(zone).dateComponents([.year, .month, .day, .hour], from: day) == DateComponents(year: 2037, month: 6, day: 1, hour: 0))
    }
}

@Test func aMonthNameInTheDateIsNotAPersonName() throws {
    let todo = try parse("review April 9 2037 at 3pm")
    #expect(personNames(in: todo.title).isEmpty)
}

@Test func namesAreFoundInTheTitle() {
    #expect(personNames(in: "meeting with Sam") == ["Sam"])
    #expect(personNames(in: "lunch with Sam and Priya") == ["Sam", "Priya"])
    #expect(personNames(in: "meeting with Sam Smith") == ["Sam Smith"])
    #expect(personNames(in: "sync with Zoë") == ["Zoë"])
    #expect(personNames(in: "pay Mark the rent") == ["Mark"])
}

@Test func aLineWithoutANameOrAWordThatLooksLikeOneHasNoNames() {
    #expect(personNames(in: "standup").isEmpty)
    #expect(personNames(in: "we will meet to mark the date").isEmpty)
    #expect(personNames(in: "meet 李雷 tomorrow").isEmpty)
    #expect(personNames(in: "").isEmpty)
}

@Test func aGuestIsAContactWhoseNameHoldsEveryWord() {
    let sam = contact("Sam Smith", "sam@example.com")
    let samantha = contact("Samantha Jones", "samantha@example.com")
    #expect(guest(named: "Sam", among: [sam, samantha])?.email == "sam@example.com")
    #expect(guest(named: "sam smith", among: [sam, samantha])?.email == "sam@example.com")
    #expect(guest(named: "Smith Sam", among: [sam])?.email == "sam@example.com")
}

@Test func aNameWithZeroOrManyMatchesIsNoGuest() {
    let first = contact("Sam Smith", "sam@example.com")
    let second = contact("Sam Jones", "sam.jones@example.com")
    #expect(guest(named: "Sam", among: [first, second]) == nil)
    #expect(guest(named: "Priya", among: [first, second]) == nil)
    #expect(guest(named: "Sam", among: []) == nil)
    #expect(guest(named: "Sam", among: [contact(nil, "sam@example.com")]) == nil)
    #expect(guest(named: "Sam", among: [first, contact("Sam Smith", "other@example.com")]) == nil)
}

@Test func aPersonWithTwoEmailsIsOneGuestWithTheFirstEmail() {
    let work = contact("Sam Smith", "sam@work.example.com", person: "people/1")
    let home = contact("Sam Smith", "sam@home.example.com", person: "people/1")
    #expect(guest(named: "Sam", among: [work, home])?.email == "sam@work.example.com")
    #expect(guest(named: "Sam Smith", among: [home, work])?.email == "sam@home.example.com")
    #expect(guest(named: "Sam", among: [work, home, contact("Sam Jones", "jones@example.com")]) == nil)
}

@Test func contactNamesMatchAcrossCaseAndAccents() {
    let jose = contact("José García", "jose@example.com")
    let zoe = contact("Zoë Müller", "zoe@example.com")
    let li = contact("李雷", "li@example.com")
    #expect(guest(named: "Jose", among: [jose, zoe])?.email == "jose@example.com")
    #expect(guest(named: "JOSÉ garcía", among: [jose, zoe])?.email == "jose@example.com")
    #expect(guest(named: "Zoe Muller", among: [jose, zoe])?.email == "zoe@example.com")
    #expect(guest(named: "李雷", among: [li, jose])?.email == "li@example.com")
}

@Test func aRepeatWordAtTheEndRepeatsTheTodo() throws {
    for text in ["team sync every week", "team sync weekly", "team sync weekly @work", "team sync weekly !low"] {
        let todo = try parse(text)
        #expect(todo.title == "team sync")
        #expect(todo.repeat?.rule == "FREQ=WEEKLY")
    }
}

@Test func everyWeekCanStandAnywhere() throws {
    let todo = try parse("team sync every week at 9am")
    #expect(todo.title == "team sync")
    #expect(todo.repeat?.rule == "FREQ=WEEKLY")
}

@Test func aRepeatWordInsideANounPhraseStaysInTheTitle() throws {
    for text in ["write the weekly report", "send the daily standup notes", "plan monthly budget tomorrow", "review yearly goals"] {
        let todo = try parse(text)
        #expect(todo.title.hasPrefix(text.prefix(8)))
        #expect(todo.repeat == nil)
    }
    #expect(try parse("write the weekly report").title == "write the weekly report")
}

@Test func aJoiningWordLeftAtTheEndIsTrimmed() throws {
    let cases = [
        ("standup on every weekday at 9am", "standup"),
        ("planning for March 9 2037 at 2pm", "planning"),
        ("drinks with March 9 2037 at 6pm", "drinks"),
        ("review by from March 9 2037 at 6pm", "review"),
        (": team sync March 9 2037 at 2pm", "team sync"),
        ("team sync, March 9 2037 at 2pm", "team sync"),
        ("- standup: ", "standup"),
    ]
    for (text, title) in cases {
        #expect(try parse(text).title == title)
    }
}

@Test func everyOtherWeekdayRepeatsEveryTwoWeeks() throws {
    let todo = try parse("gym every other tuesday")
    #expect(todo.title == "gym")
    #expect(todo.repeat?.rule == "FREQ=WEEKLY;INTERVAL=2;BYDAY=TU")
    #expect(try parse("gym every tuesday").repeat?.rule == "FREQ=WEEKLY;BYDAY=TU")
}

@Test func noonThatHasPassedMovesToTomorrowLikeTwelvePm() throws {
    let afternoon = newYorkToday(at: 15)
    let twelve = try parse("call at 12pm", now: afternoon)
    #expect(twelve.due?.date == afternoon.addingTimeInterval(21 * 3600))
    for text in ["call at noon", "call noon"] {
        let noon = try parse(text, now: afternoon)
        #expect(noon.title == "call")
        #expect(noon.due?.date == twelve.due?.date)
    }
}

@Test func tonightThatHasPassedMovesToTomorrow() throws {
    let lateNight = newYorkToday(at: 23, 30)
    let todo = try parse("call tonight", now: lateNight)
    #expect(todo.title == "call")
    #expect(try #require(todo.due?.date) > lateNight)
}

@Test func aDayThatPassedWithoutAYearMeansItsNextOccurrence() throws {
    let now = Date.now
    let today = Calendar.gregorian(newYork).component(.day, from: now)
    let ordinal = NumberFormatter()
    ordinal.numberStyle = .ordinal
    ordinal.locale = Locale(identifier: "en_US")
    let monthDay = now.formatted(Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: newYork).month(.abbreviated).day())
    for text in ["standup on the \(ordinal.string(from: today as NSNumber)!) at 12:01am", "standup \(monthDay) 12:01am"] {
        let todo = try parse(text, now: now)
        #expect(todo.title == "standup")
        #expect(try #require(todo.due?.date) > now)
    }
}

@Test func aDateWithAYearIsNeverMoved() throws {
    #expect(try parse("report March 9 2001 at 2pm").due?.date == at("2001-03-09 14:00", newYork))
}

@Test func aRangeAcrossDaysKeepsItsEnd() throws {
    let text = "flight March 9 2037 9am to March 10 2037 5pm"
    let flight = try edit(text)
    #expect(flight.title == "flight")
    #expect(flight.start == at("2037-03-09 09:00", newYork))
    #expect(flight.length == 32 * 60)
    #expect(try plan(flight)["end"] == at("2037-03-10 17:00", newYork).formatted(.iso8601))
    #expect(try parse(text).estimateMinutes == nil)
    #expect(try capture(text, as: .todo).todo.estimateMinutes == nil)
}

@Test func aRelativeHourOrMinuteCountIsRead() throws {
    let now = at("2037-03-09 10:00", newYork).addingTimeInterval(30)
    let hours = try parse("call in 2 hours", now: now)
    #expect(hours.title == "call")
    #expect(hours.due?.date == at("2037-03-09 12:00", newYork))
    #expect(try parse("call in 90 minutes", now: now).due?.date == at("2037-03-09 11:30", newYork))
    #expect(try parse("in 5 mins stretch", now: now).due?.date == at("2037-03-09 10:05", newYork))
}

@Test func noonAndMidnightNeedNoAt() throws {
    for (word, hour) in [("noon", 12), ("midnight", 0)] {
        let todo = try parse("call \(word)")
        #expect(todo.title == "call")
        #expect(Calendar.gregorian(newYork).component(.hour, from: try #require(todo.due?.date)) == hour)
        #expect(try #require(todo.due?.date) > .now)
    }
}

@Test func anAllDayRangeKeepsEveryDay() throws {
    let cases = [
        ("trip from dec 20 2037 to dec 22 2037", "2037-12-20", "2037-12-23"),
        ("trip from march 7 2037 to march 9 2037", "2037-03-07", "2037-03-10"),
        ("trip from march 8 2037 to march 10 2037", "2037-03-08", "2037-03-11"),
        ("trip from oct 31 2037 to nov 2 2037", "2037-10-31", "2037-11-03"),
    ]
    for (text, start, end) in cases {
        let trip = try edit(text, as: .event)
        #expect(trip.title == "trip")
        #expect(try plan(trip) == ["start": start, "end": end])
        #expect(try capture(text).todo.estimateMinutes == nil)
        #expect(try parse(text).estimateMinutes == nil)
    }
}

@Test func aJoiningWordStaysUnlessItTouchedARemovedToken() throws {
    let cases = [
        ("on call handoff", "on call handoff"),
        ("for Sam buy cake", "for Sam buy cake"),
        ("log in with", "log in with"),
        ("sign up at", "sign up at"),
        ("pay Sam on March 9 2037 with a card", "pay Sam with a card"),
        ("call by phone tomorrow for 30m", "call by phone"),
    ]
    for (text, title) in cases {
        #expect(try parse(text).title == title)
    }
}

@Test func everyListsTheDaysItRepeatsOn() throws {
    let cases = [
        ("sync every 2 weeks on mon and thu at 9am", "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH"),
        ("sync every monday and thursday 9am", "FREQ=WEEKLY;BYDAY=MO,TH"),
        ("sync every tuesday, friday and sunday", "FREQ=WEEKLY;BYDAY=TU,FR,SU"),
        ("sync every other week on wed", "FREQ=WEEKLY;INTERVAL=2;BYDAY=WE"),
    ]
    for (text, rule) in cases {
        let todo = try parse(text)
        #expect(todo.title == "sync")
        #expect(todo.repeat?.rule == rule)
    }
    #expect(try parse("sync every sunrise").title == "sync every sunrise")
}

@Test func everyOtherWeekdayStartsOnTheNextOne() throws {
    let wednesday = at("2037-03-11 10:00", newYork)
    #expect(try parse("gym every other tuesday", now: wednesday).due?.date == at("2037-03-17 00:00", newYork))
    #expect(try parse("gym every other wednesday", now: wednesday).due?.date == at("2037-03-11 00:00", newYork))
    #expect(try parse("gym every 2 weeks on mon and thu", now: wednesday).due?.date == at("2037-03-12 00:00", newYork))
}

@Test func aHourRangeAfterADayIsATimeNotADate() throws {
    let wednesday = at("2037-03-11 10:00", newYork)
    let lunch = try parse("lunch friday 12-1", now: wednesday)
    #expect(lunch.title == "lunch")
    let when = Calendar.gregorian(newYork).dateComponents([.weekday, .hour, .minute], from: try #require(lunch.due?.date))
    #expect(when == DateComponents(hour: 12, minute: 0, weekday: 6))
    #expect(lunch.estimateMinutes == 60)
    #expect(try parse("offsite june 2-4 2037", now: wednesday).due?.date == at("2037-06-02 00:00", newYork))
}

@Test func aBareHourIsReadAsATime() throws {
    let cases = [
        ("call mom at 5", 17, 0), ("call mom at 1", 13, 0), ("call mom at 7", 7, 0), ("call mom at 6", 18, 0), ("call mom at 8", 8, 0),
        ("call mom at 11", 11, 0), ("call mom at 12", 12, 0), ("call mom at 5:30", 17, 30), ("call mom at 5am", 5, 0),
        ("call mom at 5 pm", 17, 0), ("call mom at 9:15", 9, 15),
    ]
    for (text, hour, minute) in cases {
        let todo = try parse(text)
        #expect(todo.title == "call mom")
        let time = Calendar.gregorian(newYork).dateComponents([.hour, .minute], from: try #require(todo.due?.date))
        #expect(time == DateComponents(hour: hour, minute: minute))
    }
    let leading = try parse("at 5 call mom")
    #expect(leading.title == "call mom")
    #expect(Calendar.gregorian(newYork).component(.hour, from: try #require(leading.due?.date)) == 17)
    #expect(try parse("meet at 5th street").due == nil)
    #expect(try parse("meet at 5th street").title == "meet at 5th street")
}

@Test func thisWeekendIsTheComingSaturday() throws {
    let cases = [("2037-03-11 10:00", "2037-03-14"), ("2037-03-14 23:00", "2037-03-14"), ("2037-03-15 08:00", "2037-03-21")]
    for (now, saturday) in cases {
        let todo = try parse("plan trip this weekend", now: at(now, newYork))
        #expect(todo.title == "plan trip")
        #expect(todo.due?.date == at(saturday + " 00:00", newYork))
    }
}

@Test func anOrdinalDayIsItsNextOccurrence() throws {
    let cases = [
        ("2037-03-09 10:00", "2037-04-05"), ("2037-03-05 23:00", "2037-03-05"), ("2037-03-06 08:00", "2037-04-05"),
        ("2037-12-20 08:00", "2038-01-05"),
    ]
    for (now, day) in cases {
        let todo = try parse("pay rent on the 5th", now: at(now, newYork))
        #expect(todo.title == "pay rent")
        #expect(todo.due?.date == at(day + " 00:00", newYork))
    }
    #expect(try parse("pay rent on the 31st", now: at("2037-04-01 10:00", newYork)).due?.date == at("2037-05-31 00:00", newYork))
    #expect(try parse("buy the 3rd edition").due == nil)
}
