import Foundation
import Testing

@testable import Moneta

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
private let kiritimati = TimeZone(identifier: "Pacific/Kiritimati")!
private let pagoPago = TimeZone(identifier: "Pacific/Pago_Pago")!
private let lordHowe = TimeZone(identifier: "Australia/Lord_Howe")!

let systemZone = TimeZone.current

private func parse(_ text: String, in zone: TimeZone = newYork, now: Date = .now) async throws -> Todo {
    try await Todo(parsing: text, lists: lists, in: zone, now: now)
}

private func capture(_ text: String, as kind: Capture.Kind? = nil, in zone: TimeZone = newYork) async throws -> Capture {
    try await Capture(parsing: text, lists: lists, as: kind, in: zone)
}

private func edit(_ text: String, as kind: Capture.Kind? = nil, in zone: TimeZone = newYork) async throws -> EventEdit {
    try await Capture(parsing: text, lists: lists, as: kind, in: zone).event(in: zone)
}

private func newYorkToday(at hour: Int, _ minute: Int = 0) -> Date {
    Calendar.gregorian(newYork).date(bySettingHour: hour, minute: minute, second: 0, of: .now)!
}

private func contact(_ name: String?, _ email: String, person: String? = nil) -> Contact {
    Contact(person: person ?? email, name: name, email: email, photo: nil)
}

@Test func captureReadsEveryFieldInTheGivenZone() async throws {
    let text = "meeting with Sam on March 9 2037 at 2pm for 30m every week @work !high"
    for zone in [newYork, tokyo, kiritimati, pagoPago] {
        let todo = try await parse(text, in: zone)
        #expect(todo.title == "meeting with Sam")
        #expect(todo.due?.date(in: newYork) == at("2037-03-09 14:00", zone))
        #expect(todo.estimateMinutes == 30)
        #expect(todo.repeat?.rule == "FREQ=WEEKLY")
        #expect(todo.listId == "w1")
        #expect(todo.priority == .high)
    }
}

@Test func aLineWithATimeIsAnEventAndOtherLinesAreTodos() async throws {
    let timed = try await capture("lunch March 9 2037 at noon")
    let dated = try await capture("renew passport March 9 2037")
    let plain = try await capture("buy milk")
    #expect(timed.kind == .event)
    #expect(dated.kind == .todo)
    #expect(plain.kind == .todo)
}

@Test func aChosenKindBeatsTheLine() async throws {
    #expect(try await capture("lunch March 9 2037 at noon", as: .todo).kind == .todo)
    #expect(try await capture("renew passport March 9 2037", as: .event).kind == .event)
    #expect(try await edit("renew passport March 9 2037", as: .event).allDay == true)
    await #expect(throws: HTTPError.self) { try await capture("buy milk", as: .event) }
}

@Test func aRepeatBecomesAnEventRuleAndATodoRepeat() async throws {
    #expect(try await edit("sync March 9 2037 at 2pm every week").recurrence == ["RRULE:FREQ=WEEKLY"])
    #expect(try await edit("standup March 9 2037 at 9am every weekday").recurrence == ["RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"])
    #expect(try await edit("sync March 9 2037 at 2pm").recurrence == nil)
    #expect(try await capture("sync March 9 2037 at 2pm every week", as: .todo).todo.repeat?.rule == "FREQ=WEEKLY")
}

@Test func aTodoCaptureRefusesAnEstimateOver24Hours() async throws {
    await #expect(throws: HTTPError.self) { try await capture("trip March 9 2037 to March 11 2037", as: .todo) }
    #expect(try await capture("trip March 9 2037 to March 11 2037", as: .event).todo.estimateMinutes == 3 * 1440)
}

@Test func anEventCarriesTheParsedFields() async throws {
    let sync = try await edit("sync March 9 2037 at 2pm for 45m every 2 weeks", in: tokyo)
    #expect(sync.title == "sync")
    #expect(sync.start == at("2037-03-09 14:00", tokyo))
    #expect(sync.length == 45)
    #expect(sync.allDay == nil)
    #expect(sync.startZone == tokyo)
    #expect(sync.recurrence == ["RRULE:FREQ=WEEKLY;INTERVAL=2"])
    var withGuest = try await capture("sync March 9 2037 at 2pm")
    withGuest.guests = [contact("Sam Smith", "sam@example.com")]
    #expect(withGuest.event(in: newYork).guests == ["sam@example.com"])
}

@Test func anAllDayEventStartsOnTheSameDayInTheCaptureZone() async throws {
    for zone in [newYork, tokyo, kiritimati, pagoPago] {
        let start = try #require(await edit("conference March 9 2037", as: .event, in: zone).start)
        let day = Calendar.gregorian(zone).dateComponents([.year, .month, .day, .hour], from: start)
        #expect(day == DateComponents(year: 2037, month: 3, day: 9, hour: 0))
    }
}

@Test func tomorrowMeansTomorrowInTheCaptureZone() async throws {
    for zone in [kiritimati, tokyo, newYork, pagoPago, lordHowe] {
        let calendar = Calendar.gregorian(zone)
        let todo = try await parse("call tomorrow at 9am", in: zone)
        let tomorrow = calendar.adding(days: 1, to: calendar.startOfDay(for: .now))
        #expect(todo.due?.date(in: newYork) == calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow))
    }
}

@Test func aNineAmLineKeepsItsWallClockOnDaylightSavingDays() async throws {
    let spring = try await parse("run March 8 2037 9am to 5pm")
    #expect(spring.due?.date(in: newYork) == at("2037-03-08 09:00", newYork))
    #expect(spring.estimateMinutes == 480)
    let fall = try await parse("run November 1 2037 9am to 5pm")
    #expect(fall.due?.date(in: newYork) == at("2037-11-01 09:00", newYork))
    #expect(fall.estimateMinutes == 480)
    let half = try await parse("run April 5 2037 9am", in: lordHowe)
    #expect(half.due?.date(in: newYork) == at("2037-04-05 09:00", lordHowe))
}

@Test func aTimeThatDoesNotExistMovesForwardAndARepeatedTimeIsTheFirstOne() async throws {
    let gap = try #require(await parse("party March 8 2037 at 2:30am").due?.date(in: newYork))
    #expect(Calendar.gregorian(newYork).dateComponents([.hour, .minute], from: gap) == DateComponents(hour: 3, minute: 30))
    let repeated = try #require(await parse("party November 1 2037 at 1:30am").due?.date(in: newYork))
    #expect(repeated == at("2037-11-01 01:30", newYork))
}

@Test func twelveAmStartsTheDayAndMidnightEndsIt() async throws {
    let todo = try await parse("pay bills March 9 2037 at 12am")
    #expect(todo.title == "pay bills")
    #expect(todo.due?.date(in: newYork) == at("2037-03-09 00:00", newYork))
    let midnight = try await parse("pay bills March 9 2037 at midnight")
    #expect(midnight.due?.date(in: newYork) == at("2037-03-10 00:00", newYork))
    let night = try await parse("pay bills March 9 2037 11:59pm for 2m")
    #expect(night.due?.date(in: newYork) == at("2037-03-09 23:59", newYork))
    #expect(night.estimateMinutes == 2)
}

@Test func aTimeRangeSetsTheLength() async throws {
    let todo = try await parse("standup March 9 2037 from 9:30am to 10:15am")
    #expect(todo.title == "standup")
    #expect(todo.due?.date(in: newYork) == at("2037-03-09 09:30", newYork))
    #expect(todo.estimateMinutes == 45)
}

@Test func aLineWithoutATimeIsADayTodo() async throws {
    for zone in [newYork, kiritimati, pagoPago] {
        let todo = try await parse("book flights March 9 2037", in: zone)
        #expect(todo.title == "book flights")
        guard case .day(let day)? = todo.due else { Issue.record("expected a day"); return }
        #expect(day == DateComponents(year: 2037, month: 3, day: 9))
    }
    #expect(try await parse("buy milk").due == nil)
}

@Test func aRepeatingDayKeepsItsDayInEveryZone() async throws {
    for zone in [newYork, tokyo, kiritimati, pagoPago] {
        let todo = try await parse("conference June 1 2037 every year", in: zone)
        guard case .day(let day)? = todo.due else { Issue.record("expected a day"); return }
        #expect(day == DateComponents(year: 2037, month: 6, day: 1))
    }
}

@Test func aMonthNameInTheDateIsNotAPersonName() async throws {
    let todo = try await parse("review April 9 2037 at 3pm")
    #expect(SentenceCapture.personNames(in: todo.title).isEmpty)
}

@Test func namesAreFoundInTheTitle() async {
    #expect(SentenceCapture.personNames(in: "meeting with Sam") == ["Sam"])
    #expect(SentenceCapture.personNames(in: "lunch with Sam and Priya") == ["Sam", "Priya"])
    #expect(SentenceCapture.personNames(in: "meeting with Sam Smith") == ["Sam Smith"])
    #expect(SentenceCapture.personNames(in: "sync with Zoë") == ["Zoë"])
    #expect(SentenceCapture.personNames(in: "pay Mark the rent") == ["Mark"])
}

@Test func aLineWithoutANameOrAWordThatLooksLikeOneHasNoNames() async {
    #expect(SentenceCapture.personNames(in: "standup").isEmpty)
    #expect(SentenceCapture.personNames(in: "we will meet to mark the date").isEmpty)
    #expect(SentenceCapture.personNames(in: "meet 李雷 tomorrow").isEmpty)
    #expect(SentenceCapture.personNames(in: "").isEmpty)
}

@Test func aGuestIsAContactWhoseNameHoldsEveryWord() async {
    let sam = contact("Sam Smith", "sam@example.com")
    let samantha = contact("Samantha Jones", "samantha@example.com")
    #expect(SentenceCapture.guest(named: "Sam", among: [sam, samantha])?.email == "sam@example.com")
    #expect(SentenceCapture.guest(named: "sam smith", among: [sam, samantha])?.email == "sam@example.com")
    #expect(SentenceCapture.guest(named: "Smith Sam", among: [sam])?.email == "sam@example.com")
}

@Test func aNameWithZeroOrManyMatchesIsNoGuest() async {
    let first = contact("Sam Smith", "sam@example.com")
    let second = contact("Sam Jones", "sam.jones@example.com")
    #expect(SentenceCapture.guest(named: "Sam", among: [first, second]) == nil)
    #expect(SentenceCapture.guest(named: "Priya", among: [first, second]) == nil)
    #expect(SentenceCapture.guest(named: "Sam", among: []) == nil)
    #expect(SentenceCapture.guest(named: "Sam", among: [contact(nil, "sam@example.com")]) == nil)
    #expect(SentenceCapture.guest(named: "Sam", among: [first, contact("Sam Smith", "other@example.com")]) == nil)
}

@Test func aPersonWithTwoEmailsIsOneGuestWithTheFirstEmail() async {
    let work = contact("Sam Smith", "sam@work.example.com", person: "people/1")
    let home = contact("Sam Smith", "sam@home.example.com", person: "people/1")
    #expect(SentenceCapture.guest(named: "Sam", among: [work, home])?.email == "sam@work.example.com")
    #expect(SentenceCapture.guest(named: "Sam Smith", among: [home, work])?.email == "sam@home.example.com")
    #expect(SentenceCapture.guest(named: "Sam", among: [work, home, contact("Sam Jones", "jones@example.com")]) == nil)
}

@Test func contactNamesMatchAcrossCaseAndAccents() async {
    let jose = contact("José García", "jose@example.com")
    let zoe = contact("Zoë Müller", "zoe@example.com")
    let li = contact("李雷", "li@example.com")
    #expect(SentenceCapture.guest(named: "Jose", among: [jose, zoe])?.email == "jose@example.com")
    #expect(SentenceCapture.guest(named: "JOSÉ garcía", among: [jose, zoe])?.email == "jose@example.com")
    #expect(SentenceCapture.guest(named: "Zoe Muller", among: [jose, zoe])?.email == "zoe@example.com")
    #expect(SentenceCapture.guest(named: "李雷", among: [li, jose])?.email == "li@example.com")
}

@Test func aRepeatWordAtTheEndRepeatsTheTodo() async throws {
    for text in ["team sync every week", "team sync weekly", "team sync weekly @work", "team sync weekly !low"] {
        let todo = try await parse(text)
        #expect(todo.title == "team sync")
        #expect(todo.repeat?.rule == "FREQ=WEEKLY")
    }
}

@Test func everyWeekCanStandAnywhere() async throws {
    let todo = try await parse("team sync every week at 9am")
    #expect(todo.title == "team sync")
    #expect(todo.repeat?.rule == "FREQ=WEEKLY")
}

@Test func aRepeatWordInsideANounPhraseStaysInTheTitle() async throws {
    for text in ["write the weekly report", "send the daily standup notes", "plan monthly budget tomorrow", "review yearly goals"] {
        let todo = try await parse(text)
        #expect(todo.title.hasPrefix(text.prefix(8)))
        #expect(todo.repeat == nil)
    }
    #expect(try await parse("write the weekly report").title == "write the weekly report")
}

@Test func aJoiningWordLeftAtTheEndIsTrimmed() async throws {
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
        #expect(try await parse(text).title == title)
    }
}

@Test func everyOtherWeekdayRepeatsEveryTwoWeeks() async throws {
    let todo = try await parse("gym every other tuesday")
    #expect(todo.title == "gym")
    #expect(todo.repeat?.rule == "FREQ=WEEKLY;INTERVAL=2;BYDAY=TU")
    #expect(try await parse("gym every tuesday").repeat?.rule == "FREQ=WEEKLY;BYDAY=TU")
}

@Test func noonThatHasPassedMovesToTomorrowLikeTwelvePm() async throws {
    let afternoon = newYorkToday(at: 15)
    let twelve = try await parse("call at 12pm", now: afternoon)
    #expect(twelve.due?.date(in: newYork) == afternoon.addingTimeInterval(21 * 3600))
    for text in ["call at noon", "call noon"] {
        let noon = try await parse(text, now: afternoon)
        #expect(noon.title == "call")
        #expect(noon.due?.date(in: newYork) == twelve.due?.date(in: newYork))
    }
}

@Test func tonightThatHasPassedMovesToTomorrow() async throws {
    let lateNight = newYorkToday(at: 23, 30)
    let todo = try await parse("call tonight", now: lateNight)
    #expect(todo.title == "call")
    #expect(try #require(todo.due?.date(in: newYork)) > lateNight)
}

@Test func aDayThatPassedWithoutAYearMeansItsNextOccurrence() async throws {
    let now = Date.now
    let today = Calendar.gregorian(newYork).component(.day, from: now)
    let ordinal = NumberFormatter()
    ordinal.numberStyle = .ordinal
    ordinal.locale = Locale(identifier: "en_US")
    let monthDay = now.formatted(Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: newYork).month(.abbreviated).day())
    for text in ["standup on the \(ordinal.string(from: today as NSNumber)!) at 12:01am", "standup \(monthDay) 12:01am"] {
        let todo = try await parse(text, now: now)
        #expect(todo.title == "standup")
        #expect(try #require(todo.due?.date(in: newYork)) > now)
    }
}

@Test func aDateWithAYearIsNeverMoved() async throws {
    #expect(try await parse("report March 9 2001 at 2pm").due?.date(in: newYork) == at("2001-03-09 14:00", newYork))
}

@Test func aRangeAcrossDaysKeepsItsEnd() async throws {
    let text = "flight March 9 2037 9am to March 10 2037 5pm"
    let flight = try await edit(text)
    #expect(flight.title == "flight")
    #expect(flight.start == at("2037-03-09 09:00", newYork))
    #expect(flight.length == 32 * 60)
    #expect(try plan(flight)["end"] == at("2037-03-10 17:00", newYork).formatted(.iso8601))
    #expect(try await parse(text).estimateMinutes == 32 * 60)
    await #expect(throws: HTTPError.self) { try await capture(text, as: .todo) }
}

@Test func aRelativeHourOrMinuteCountIsRead() async throws {
    let now = at("2037-03-09 10:00", newYork).addingTimeInterval(30)
    let hours = try await parse("call in 2 hours", now: now)
    #expect(hours.title == "call")
    #expect(hours.due?.date(in: newYork) == at("2037-03-09 12:00", newYork))
    #expect(try await parse("call in 90 minutes", now: now).due?.date(in: newYork) == at("2037-03-09 11:30", newYork))
    #expect(try await parse("in 5 mins stretch", now: now).due?.date(in: newYork) == at("2037-03-09 10:05", newYork))
}

@Test func noonAndMidnightNeedNoAt() async throws {
    for (word, hour) in [("noon", 12), ("midnight", 0)] {
        let todo = try await parse("call \(word)")
        #expect(todo.title == "call")
        #expect(Calendar.gregorian(newYork).component(.hour, from: try #require(todo.due?.date(in: newYork))) == hour)
        #expect(try #require(todo.due?.date(in: newYork)) > .now)
    }
}

@Test func anAllDayRangeKeepsEveryDay() async throws {
    let cases = [
        ("trip from dec 20 2037 to dec 22 2037", "2037-12-20", "2037-12-23"),
        ("trip from march 7 2037 to march 9 2037", "2037-03-07", "2037-03-10"),
        ("trip from march 8 2037 to march 10 2037", "2037-03-08", "2037-03-11"),
        ("trip from oct 31 2037 to nov 2 2037", "2037-10-31", "2037-11-03"),
    ]
    for (text, start, end) in cases {
        let trip = try await edit(text, as: .event)
        #expect(trip.title == "trip")
        #expect(try plan(trip) == ["start": start, "end": end])
        await #expect(throws: HTTPError.self) { try await capture(text) }
    }
}

@Test func aJoiningWordStaysUnlessItTouchedARemovedToken() async throws {
    let cases = [
        ("on call handoff", "on call handoff"),
        ("for Sam buy cake", "for Sam buy cake"),
        ("log in with", "log in with"),
        ("sign up at", "sign up at"),
        ("pay Sam on March 9 2037 with a card", "pay Sam with a card"),
        ("call by phone tomorrow for 30m", "call by phone"),
    ]
    for (text, title) in cases {
        #expect(try await parse(text).title == title)
    }
}

@Test func everyListsTheDaysItRepeatsOn() async throws {
    let cases = [
        ("sync every 2 weeks on mon and thu at 9am", "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH"),
        ("sync every monday and thursday 9am", "FREQ=WEEKLY;BYDAY=MO,TH"),
        ("sync every tuesday, friday and sunday", "FREQ=WEEKLY;BYDAY=TU,FR,SU"),
        ("sync every other week on wed", "FREQ=WEEKLY;INTERVAL=2;BYDAY=WE"),
    ]
    for (text, rule) in cases {
        let todo = try await parse(text)
        #expect(todo.title == "sync")
        #expect(todo.repeat?.rule == rule)
    }
    #expect(try await parse("sync every sunrise").title == "sync every sunrise")
}

@Test func everyOtherWeekdayStartsOnTheNextOne() async throws {
    let wednesday = at("2037-03-11 10:00", newYork)
    #expect(try await parse("gym every other tuesday", now: wednesday).due?.date(in: newYork) == at("2037-03-17 00:00", newYork))
    #expect(try await parse("gym every other wednesday", now: wednesday).due?.date(in: newYork) == at("2037-03-11 00:00", newYork))
    #expect(try await parse("gym every 2 weeks on mon and thu", now: wednesday).due?.date(in: newYork) == at("2037-03-12 00:00", newYork))
}

@Test func aHourRangeAfterADayIsATimeNotADate() async throws {
    let wednesday = at("2037-03-11 10:00", newYork)
    let lunch = try await parse("lunch friday 12-1", now: wednesday)
    #expect(lunch.title == "lunch")
    let when = Calendar.gregorian(newYork).dateComponents([.weekday, .hour, .minute], from: try #require(lunch.due?.date(in: newYork)))
    #expect(when == DateComponents(hour: 12, minute: 0, weekday: 6))
    #expect(lunch.estimateMinutes == 60)
    #expect(try await parse("offsite june 2-4 2037", now: wednesday).due?.date(in: newYork) == at("2037-06-02 00:00", newYork))
}

@Test func aBareHourIsReadAsATime() async throws {
    let cases = [
        ("call mom at 5", 17, 0), ("call mom at 1", 13, 0), ("call mom at 7", 7, 0), ("call mom at 6", 18, 0), ("call mom at 8", 8, 0),
        ("call mom at 11", 11, 0), ("call mom at 12", 12, 0), ("call mom at 5:30", 17, 30), ("call mom at 5am", 5, 0),
        ("call mom at 5 pm", 17, 0), ("call mom at 9:15", 9, 15),
    ]
    for (text, hour, minute) in cases {
        let todo = try await parse(text)
        #expect(todo.title == "call mom")
        let time = Calendar.gregorian(newYork).dateComponents([.hour, .minute], from: try #require(todo.due?.date(in: newYork)))
        #expect(time == DateComponents(hour: hour, minute: minute))
    }
    let leading = try await parse("at 5 call mom")
    #expect(leading.title == "call mom")
    #expect(Calendar.gregorian(newYork).component(.hour, from: try #require(leading.due?.date(in: newYork))) == 17)
    #expect(try await parse("meet at 5th street").due == nil)
    #expect(try await parse("meet at 5th street").title == "meet at 5th street")
}

@Test func thisWeekendIsTheComingSaturday() async throws {
    let cases = [("2037-03-11 10:00", "2037-03-14"), ("2037-03-14 23:00", "2037-03-14"), ("2037-03-15 08:00", "2037-03-21")]
    for (now, saturday) in cases {
        let todo = try await parse("plan trip this weekend", now: at(now, newYork))
        #expect(todo.title == "plan trip")
        #expect(todo.due?.date(in: newYork) == at(saturday + " 00:00", newYork))
    }
}

@Test func anOrdinalDayIsItsNextOccurrence() async throws {
    let cases = [
        ("2037-03-09 10:00", "2037-04-05"), ("2037-03-05 23:00", "2037-03-05"), ("2037-03-06 08:00", "2037-04-05"),
        ("2037-12-20 08:00", "2038-01-05"),
    ]
    for (now, day) in cases {
        let todo = try await parse("pay rent on the 5th", now: at(now, newYork))
        #expect(todo.title == "pay rent")
        #expect(todo.due?.date(in: newYork) == at(day + " 00:00", newYork))
    }
    #expect(try await parse("pay rent on the 31st", now: at("2037-04-01 10:00", newYork)).due?.date(in: newYork) == at("2037-05-31 00:00", newYork))
    #expect(try await parse("buy the 3rd edition").due == nil)
}
