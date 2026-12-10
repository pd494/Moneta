import Foundation
import Testing

@testable import Moneta

let lists = [
    TodoList(id: "inbox", name: "Inbox", orderKey: ""),
    TodoList(id: "w1", name: "Work", orderKey: "a"),
]

private let local = Calendar.gregorian(systemZone)

private func parse(_ text: String, now: Date = .now) -> Todo? {
    try? inZone(systemZone) { try Todo(parsing: text, lists: lists, now: now) }
}

private func newYorkTime(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    Calendar.gregorian(newYork).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func today(at hour: Int, _ minute: Int, plusDays days: Int = 0) -> Date {
    let day = local.date(byAdding: .day, value: days, to: .now)!
    return local.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
}

private func daysFromToday(_ due: Due?) -> Int? {
    due.map { local.dateComponents([.day], from: local.startOfDay(for: .now), to: $0.date).day! }
}

private func parts(_ due: Due?) -> DateComponents? {
    due.map { local.dateComponents([.weekday, .hour, .minute], from: $0.date) }
}

@Test func captureReadsEveryField() throws {
    let todo = try #require(parse("meeting with Sam thursday 2pm for 30m every week @work !high"))
    #expect(todo.title == "meeting with Sam")
    #expect(todo.listId == "w1")
    #expect(todo.priority == .high)
    #expect(todo.estimateMinutes == 30)
    #expect(todo.repeat?.rule == "FREQ=WEEKLY")
    #expect(parts(todo.due)?.weekday == 5)
    #expect(parts(todo.due)?.hour == 14)
    #expect(parts(todo.due)?.minute == 0)
}

@Test func aTimeWithWordsIsADueTime() throws {
    let todo = try #require(parse("call mom 2pm"))
    #expect(todo.title == "call mom")
    #expect(parts(todo.due)?.hour == 14)
}

@Test func aDateWithoutATimeIsADueDay() throws {
    let todo = try #require(parse("write report friday"))
    guard case .day(let date) = todo.due else { Issue.record("due was \(String(describing: todo.due))"); return }
    #expect(date == local.startOfDay(for: date))
    #expect(local.component(.weekday, from: date) == 6)
}

@Test func anUnknownListStaysInTheTitle() throws {
    let todo = try #require(parse("email Sam @nowhere"))
    #expect(todo.title == "email Sam @nowhere")
    #expect(todo.listId == "inbox")
}

@Test func aListNameIgnoresCase() throws {
    let todo = try #require(parse("@WORK plan sprint"))
    #expect(todo.title == "plan sprint")
    #expect(todo.listId == "w1")
}

@Test func aBareAtSignStaysInTheTitle() throws {
    #expect(try #require(parse("meet @ noon")).title.contains("@"))
}

@Test func aRepeatWithoutADateIsDueToday() throws {
    let todo = try #require(parse("water plants every week"))
    #expect(todo.title == "water plants")
    #expect(todo.repeat?.rule == "FREQ=WEEKLY")
    #expect(daysFromToday(todo.due) == 0)
}

@Test func emojiTitlesSurvive() throws {
    let todo = try #require(parse("🎉 party 🥳 friday @work"))
    #expect(todo.title == "🎉 party 🥳")
    #expect(todo.listId == "w1")
    #expect(todo.due != nil)
}

@Test func lengthsAcceptHoursAndMinutes() throws {
    #expect(parse("deep work for 2h")?.estimateMinutes == 120)
    #expect(parse("standup for 15 minutes")?.estimateMinutes == 15)
    #expect(parse("long task FOR 90M")?.estimateMinutes == 90)
}

@Test func aTimeRangeSetsTheEstimate() throws {
    let todo = try #require(parse("gym tomorrow 12pm to 1pm"))
    #expect(todo.estimateMinutes == 60)
}

@Test func anUnknownPriorityStaysInTheTitle() throws {
    let todo = try #require(parse("fix bug !urgent"))
    #expect(todo.title == "fix bug !urgent")
    #expect(todo.priority == nil)
}

@Test func textWithoutATitleIsRejected() {
    #expect(parse("!high") == nil)
    #expect(parse("   ") == nil)
    #expect(parse("@work every day") == nil)
}

@Test(arguments: ["2pm", "at 2pm", "tomorrow", "tomorrow 9am", "March 9 2037 at 2pm", "friday for 30m", "daily", "every week"])
func aLineWithOnlyADateNeedsATitle(text: String) {
    #expect { try Todo(parsing: text, lists: lists) } throws: { ($0 as? HTTPError)?.message == "the text needs a title" }
}

@Test func groupsFollowTheDueDay() throws {
    let now = Date.now
    func day(_ offset: Int) -> Due {
        .day(local.startOfDay(for: local.adding(days: offset, to: now)))
    }
    var todo = Todo(title: "x")
    inZone(systemZone) {
        #expect(todo.group(on: now) == .noDate)
        todo.due = .at(now)
        #expect(todo.group(on: now) == .today)
        todo.due = day(-1)
        #expect(todo.group(on: now) == .yesterday)
        todo.due = day(-2)
        #expect(todo.group(on: now) == .earlier)
        todo.due = day(-400)
        #expect(todo.group(on: now) == .earlier)
        todo.due = day(2)
        #expect(todo.group(on: now) == .later)
        todo.completedAt = now
        #expect(todo.group(on: now) == .completed)
    }
}

@Test func aDueDayIsACivilDay() throws {
    let day = try #require(local.date(from: DateComponents(year: 2026, month: 3, day: 8)))
    try inZone(systemZone) {
        let data = try JSONEncoder().encode(Due.day(day))
        #expect(String(decoding: data, as: UTF8.self) == #"{"day":"2026-03-08"}"#)
        #expect(try JSONDecoder().decode(Due.self, from: data).date == day)
    }
}

@Test func aDueOptionIsReadInTheZoneSetBeforeIt() throws {
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    let time = try inZone(tokyo) { try Due(parsing: "Dec 1 2037 5pm") }
    #expect(time.date == Calendar.gregorian(tokyo).date(from: DateComponents(year: 2037, month: 12, day: 1, hour: 17)))
    let day = try inZone(newYork) { try Due(parsing: "Dec 2 2037") }
    #expect(inZone(newYork) { day.text } == "2037-12-02")
    #expect(throws: HTTPError.self) { try Due(parsing: "friday please") }
    #expect(throws: HTTPError.self) { try Due(parsing: "someday") }
}

@Test func aDueTimeKeepsItsInstant() throws {
    let data = Data(#"{"at":1700000000000}"#.utf8)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    #expect(try decoder.decode(Due.self, from: data).date == Date(timeIntervalSince1970: 1_700_000_000))
}

@Test func aRecordWithoutOptionalFieldsDecodes() throws {
    let data = Data(#"{"id":"t-001","title":"Write report","listId":"inbox","orderKey":"a0","due":{"day":"2026-12-09"},"estimateMinutes":45}"#.utf8)
    let todo = try JSONDecoder().decode(Todo.self, from: data)
    #expect(todo.notes == nil)
    #expect(todo.estimateMinutes == 45)
    #expect(todo.parentId == nil)
}

@Test func aRepeatHasTheStoredShape() throws {
    let data = try JSONEncoder().encode(Repeat(rule: "FREQ=DAILY"))
    #expect(try JSONDecoder().decode([String: String].self, from: data) == ["kind": "schedule", "rule": "FREQ=DAILY"])
}

private func order(_ items: [(id: String, orderKey: String)], applying keys: [String: String]) -> [String] {
    var items = items
    for index in items.indices {
        if let key = keys[items[index].id] { items[index].orderKey = key }
    }
    return items.sorted { ($0.orderKey, $0.id) < ($1.orderKey, $1.id) }.map(\.id)
}

private func key(_ value: Int) -> String {
    String(format: "%019ld", value)
}

@Test func placingAfterAnItemUsesTheGapAfterIt() throws {
    let items = [("a", key(10)), ("b", key(50)), ("c", key(90))]
    #expect(order(items + [("x", "")], applying: try orderKeys(placing: ["x"], after: "a", among: items)) == ["a", "x", "b", "c"])
    #expect(order(items, applying: try orderKeys(placing: ["c"], after: nil, among: items)) == ["c", "a", "b"])
    #expect(order(items, applying: try orderKeys(placing: ["a"], after: "c", among: items)) == ["b", "c", "a"])
    #expect(try orderKeys(placing: ["x"], after: "a", among: items).count == 1)
    #expect(throws: HTTPError.self) { try orderKeys(placing: ["a"], after: "zz", among: items) }
}

@Test func placingAfterAnItemWorksWhenKeysTie() throws {
    let items = [("a", key(5)), ("b", key(5)), ("c", key(5)), ("d", key(9))]
    #expect(order(items + [("x", "")], applying: try orderKeys(placing: ["x"], after: "a", among: items)) == ["a", "x", "b", "c", "d"])
    #expect(order(items + [("x", "")], applying: try orderKeys(placing: ["x"], after: "b", among: items)) == ["a", "b", "x", "c", "d"])
    #expect(order(items + [("x", "")], applying: try orderKeys(placing: ["x"], after: "c", among: items)) == ["a", "b", "c", "x", "d"])
    #expect(order(items, applying: try orderKeys(placing: ["c"], after: nil, among: items)) == ["c", "a", "b", "d"])
    #expect(order(items, applying: try orderKeys(placing: ["a"], after: "b", among: items)) == ["b", "a", "c", "d"])
}

@Test func aKeyThatIsNotANumberGetsTheItemsRekeyed() throws {
    let items = [("a", "a0"), ("b", key(5)), ("c", key(9))]
    let placed = items + [("x", "")]
    #expect(order(placed, applying: try orderKeys(placing: ["x"], after: "c", among: items)) == ["b", "c", "x", "a"])
    #expect(order(placed, applying: try orderKeys(placing: ["x"], after: "a", among: items)) == ["b", "c", "a", "x"])
    #expect(order(placed, applying: try orderKeys(placing: ["x"], after: nil, among: items)) == ["x", "b", "c", "a"])
    #expect(order(items, applying: try orderKeys(placing: ["a"], after: "b", among: items)) == ["b", "a", "c"])
}

@Test func placingSeveralItemsKeepsThemTogetherAfterOne() throws {
    let base = 1 << 62
    let tight = [("a", key(base + 10)), ("b", key(base + 12)), ("c", key(base + 90))]
    let wide = [("a", key(base)), ("b", key(base + 1 << 40)), ("c", key(base + 1 << 41))]
    for items in [tight, wide] {
        let placed = items + [("x", ""), ("y", ""), ("z", "")]
        #expect(order(placed, applying: try orderKeys(placing: ["x", "y", "z"], after: "a", among: items)) == ["a", "x", "y", "z", "b", "c"])
        #expect(order(placed, applying: try orderKeys(placing: ["x", "y", "z"], after: nil, among: items)) == ["x", "y", "z", "a", "b", "c"])
        #expect(order(placed, applying: try orderKeys(placing: ["x", "y", "z"], after: "c", among: items)) == ["a", "b", "c", "x", "y", "z"])
    }
}

@Test func theSameGapSplitsAnyNumberOfTimes() throws {
    var items: [(id: String, orderKey: String)] = [("first", key(1 << 62)), ("last", key((1 << 62) + 1))]
    var expected = ["first", "last"]
    for step in 0..<200 {
        let id = "n\(step)"
        items.append((id, ""))
        expected.insert(id, at: 1)
        for (moved, key) in try orderKeys(placing: [id], after: "first", among: items) { items[items.firstIndex { $0.id == moved }!].orderKey = key }
        #expect(order(items, applying: [:]) == expected)
    }
    #expect(Set(items.map(\.orderKey)).count == items.count)
    #expect(items.allSatisfy { $0.orderKey.count == 19 })
}

@Test func tiedKeysSortById() throws {
    let items = [("b", key(5)), ("a", key(5))]
    #expect(order(items, applying: [:]) == ["a", "b"])
}

private func next(_ rule: String, due: Due?, now: Date) throws -> Due {
    try Repeat(rule: rule).next(after: due, now: now, calendar: .gregorian(newYork))
}

@Test func aDailyTodoMovesToTomorrow() throws {
    let due = try next("FREQ=DAILY", due: .day(newYorkTime(2026, 12, 9)), now: newYorkTime(2026, 12, 9, 15))
    #expect(due.date == newYorkTime(2026, 12, 10))
    guard case .day = due else { Issue.record("a due day stayed a due day"); return }
}

@Test func aWeeklyTodoKeepsItsWeekday() throws {
    let due = try next("FREQ=WEEKLY", due: .day(newYorkTime(2026, 12, 9)), now: newYorkTime(2026, 12, 9))
    #expect(due.date == newYorkTime(2026, 12, 16))
}

@Test func aWeekdayTodoSkipsTheWeekend() throws {
    let due = try next("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR", due: .day(newYorkTime(2026, 12, 11)), now: newYorkTime(2026, 12, 11))
    #expect(due.date == newYorkTime(2026, 12, 14))
}

@Test func aMonthlyTodoOnThe31stSkipsShortMonths() throws {
    var due: Due = .day(newYorkTime(2026, 1, 31))
    var seen: [Date] = []
    for _ in 0..<3 {
        due = try next("FREQ=MONTHLY", due: due, now: due.date)
        seen.append(due.date)
    }
    #expect(seen == [newYorkTime(2026, 3, 31), newYorkTime(2026, 5, 31), newYorkTime(2026, 7, 31)])
}

@Test func aMonthlyTodoOnADayOfTheMonth() throws {
    let due = try next("FREQ=MONTHLY;BYMONTHDAY=1", due: .day(newYorkTime(2026, 12, 1)), now: newYorkTime(2026, 12, 1))
    #expect(due.date == newYorkTime(2027, 1, 1))
}

@Test func aYearlyTodoOnFeb29WaitsForTheNextLeapYear() throws {
    let due = try next("FREQ=YEARLY", due: .day(newYorkTime(2028, 2, 29)), now: newYorkTime(2028, 2, 29))
    #expect(due.date == newYorkTime(2032, 2, 29))
}

@Test func aDueTimeKeepsItsClockAcrossDST() throws {
    let spring = try next("FREQ=DAILY", due: .at(newYorkTime(2026, 3, 7, 9, 30)), now: newYorkTime(2026, 3, 7, 8))
    #expect(spring.date == newYorkTime(2026, 3, 8, 9, 30))
    #expect(spring.date.timeIntervalSince(newYorkTime(2026, 3, 7, 9, 30)) == 23 * 3600)
    let fall = try next("FREQ=DAILY", due: .at(newYorkTime(2026, 10, 31, 9, 30)), now: newYorkTime(2026, 10, 31, 8))
    #expect(fall.date == newYorkTime(2026, 11, 1, 9, 30))
    #expect(fall.date.timeIntervalSince(newYorkTime(2026, 10, 31, 9, 30)) == 25 * 3600)
}

@Test func aLongPastDueMovesToTheNextOccurrenceAfterToday() throws {
    let now = newYorkTime(2026, 12, 9, 15)
    #expect(try next("FREQ=DAILY", due: .day(newYorkTime(2020, 1, 1)), now: now).date == newYorkTime(2026, 12, 10))
    #expect(try next("FREQ=WEEKLY", due: .day(newYorkTime(2020, 1, 1)), now: now).date == newYorkTime(2026, 12, 16))
    #expect(try next("FREQ=WEEKLY", due: .day(newYorkTime(2020, 1, 2)), now: now).date == newYorkTime(2026, 12, 10))
    #expect(try next("FREQ=MONTHLY;BYMONTHDAY=15", due: .at(newYorkTime(2020, 1, 15, 8)), now: now).date == newYorkTime(2026, 12, 15, 8))
    #expect(try next("FREQ=YEARLY", due: .day(newYorkTime(2020, 2, 3)), now: now).date == newYorkTime(2027, 2, 3))
}

@Test func aFutureDueMovesOnePeriodPastIt() throws {
    let due = try next("FREQ=WEEKLY", due: .day(newYorkTime(2026, 12, 18)), now: newYorkTime(2026, 12, 9))
    #expect(due.date == newYorkTime(2026, 12, 25))
}

@Test func aTodoWithoutADueRepeatsFromToday() throws {
    let due = try next("FREQ=WEEKLY", due: nil, now: newYorkTime(2026, 12, 9, 15))
    #expect(due.date == newYorkTime(2026, 12, 16))
}

@Test func everyOtherWeekSkipsAWeek() throws {
    let due = Due.day(newYorkTime(2026, 12, 9))
    #expect(try next("FREQ=WEEKLY;INTERVAL=2", due: due, now: newYorkTime(2026, 12, 9)).date == newYorkTime(2026, 12, 23))
    #expect(try next("FREQ=WEEKLY;INTERVAL=2", due: due, now: newYorkTime(2026, 12, 20)).date == newYorkTime(2026, 12, 23))
    #expect(try next("FREQ=WEEKLY;INTERVAL=2", due: due, now: newYorkTime(2026, 12, 24)).date == newYorkTime(2027, 1, 6))
    #expect(try next("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;INTERVAL=2", due: due, now: newYorkTime(2026, 12, 11)).date == newYorkTime(2026, 12, 21))
}

@Test func anIntervalCountsDaysMonthsAndYears() throws {
    #expect(try next("FREQ=DAILY;INTERVAL=3", due: .day(newYorkTime(2026, 12, 9)), now: newYorkTime(2026, 12, 9)).date == newYorkTime(2026, 12, 12))
    #expect(try next("FREQ=MONTHLY;INTERVAL=3", due: .day(newYorkTime(2026, 11, 15)), now: newYorkTime(2026, 11, 15)).date == newYorkTime(2027, 2, 15))
    #expect(try next("FREQ=YEARLY;INTERVAL=2", due: .day(newYorkTime(2026, 3, 4)), now: newYorkTime(2026, 3, 4)).date == newYorkTime(2028, 3, 4))
}

@Test func anInclusiveSearchCanReturnToday() throws {
    let now = newYorkTime(2026, 12, 9, 15)
    #expect(try Repeat(rule: "FREQ=WEEKLY;BYDAY=WE").next(after: nil, now: now, calendar: .gregorian(newYork), inclusive: true).date == newYorkTime(2026, 12, 9))
    #expect(try Repeat(rule: "FREQ=WEEKLY;BYDAY=WE").next(after: nil, now: now, calendar: .gregorian(newYork)).date == newYorkTime(2026, 12, 16))
}

@Test func aRuleWithoutAFrequencyHasNoNextDay() {
    #expect(throws: HTTPError.self) { try next("COUNT=3", due: nil, now: .now) }
}

@Test func monthlyOnTheNthIsCaptured() throws {
    let todo = try #require(parse("pay rent every month on the 1st"))
    #expect(todo.title == "pay rent")
    #expect(todo.repeat?.rule == "FREQ=MONTHLY;BYMONTHDAY=1")
    #expect(try #require(parse("file taxes every month on the 22nd")).repeat?.rule == "FREQ=MONTHLY;BYMONTHDAY=22")
    #expect(try #require(parse("sweep every month")).repeat?.rule == "FREQ=MONTHLY")
}

@Test func everyWeekdayIsCaptured() throws {
    let todo = try #require(parse("standup every weekday"))
    #expect(todo.title == "standup")
    #expect(todo.repeat?.rule == "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR")
}

@Test(arguments: [
    ("trash every monday", "trash", "FREQ=WEEKLY;BYDAY=MO"),
    ("trash EVERY Friday", "trash", "FREQ=WEEKLY;BYDAY=FR"),
    ("walk dog every day", "walk dog", "FREQ=DAILY"),
    ("stretch daily", "stretch", "FREQ=DAILY"),
    ("water plants weekly", "water plants", "FREQ=WEEKLY"),
    ("review budget monthly", "review budget", "FREQ=MONTHLY"),
    ("renew domain yearly", "renew domain", "FREQ=YEARLY"),
    ("water plants every 2 weeks", "water plants", "FREQ=WEEKLY;INTERVAL=2"),
    ("water plants every other week", "water plants", "FREQ=WEEKLY;INTERVAL=2"),
    ("change filter every 3 months", "change filter", "FREQ=MONTHLY;INTERVAL=3"),
    ("rotate tires every other year", "rotate tires", "FREQ=YEARLY;INTERVAL=2"),
    ("standup every weekday", "standup", "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"),
    ("pay rent every month on the 1st", "pay rent", "FREQ=MONTHLY;BYMONTHDAY=1"),
])
func repeatPhrasesAreCaptured(text: String, title: String, rule: String) throws {
    let todo = try #require(parse(text))
    #expect(todo.title == title)
    #expect(todo.repeat?.rule == rule)
}

@Test func aRepeatingCaptureIsDueOnItsFirstOccurrenceFromToday() throws {
    let monday = try #require(parse("trash every monday"))
    guard case .day(let date) = monday.due else { Issue.record("due was \(String(describing: monday.due))"); return }
    #expect(local.component(.weekday, from: date) == 2)
    #expect((0...6).contains(daysFromToday(monday.due)!))
    let weekday = try #require(parse("standup every weekday"))
    #expect((2...6).contains(local.component(.weekday, from: weekday.due!.date)))
    #expect((0...3).contains(daysFromToday(weekday.due)!))
    #expect(daysFromToday(try #require(parse("stretch daily")).due) == 0)
    #expect(daysFromToday(try #require(parse("water plants every 2 weeks")).due) == 0)
}

@Test func aMonthlyCaptureIsDueOnTheNextDayOfTheMonth() throws {
    func rent(on now: Date) throws -> Due? { try #require(parse("pay rent every month on the 1st", now: now)).due }
    let dec9 = try #require(local.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 15)))
    let dec1 = try #require(local.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 15)))
    let jan1 = try #require(local.date(from: DateComponents(year: 2027, month: 1, day: 1)))
    let dec1Start = local.startOfDay(for: dec1)
    #expect(try rent(on: dec9)?.date == jan1)
    #expect(try rent(on: dec1)?.date == dec1Start)
}

@Test func aRepeatingCaptureWithATimeKeepsTheClockOnTheRuleDay() throws {
    let rent = try #require(parse("pay rent every month on the 1st at 9am"))
    #expect(rent.title == "pay rent")
    let due = try #require(rent.due?.date)
    #expect(local.component(.day, from: due) == 1)
    #expect(local.component(.hour, from: due) == 9)
    #expect(local.component(.minute, from: due) == 0)
    #expect(due > .now)
    #expect(due < .now.addingTimeInterval(32 * 86400))
    let trash = try #require(parse("trash every monday at 9am"))
    #expect(trash.title == "trash")
    #expect(local.component(.weekday, from: trash.due!.date) == 2)
    #expect(local.component(.hour, from: trash.due!.date) == 9)
    #expect(trash.due!.date > .now)
}

@Test func anExplicitDateBeatsTheRepeatForTheFirstDue() throws {
    let todo = try #require(parse("standup every day tomorrow 9am"))
    #expect(todo.repeat?.rule == "FREQ=DAILY")
    #expect(todo.due?.date == today(at: 9, 0, plusDays: 1))
}

@Test func aRangeAcrossDaysSetsTheDueAndNoEstimate() throws {
    let conference = try #require(parse("conf friday 9am to saturday 5pm"))
    #expect(conference.title == "conf")
    #expect(conference.estimateMinutes == nil)
    #expect(parts(conference.due)?.weekday == 6)
    #expect(parts(conference.due)?.hour == 9)
    #expect(try #require(parse("workshop tomorrow 9am to 5pm")).estimateMinutes == 480)
}

@Test func anEstimateIsAtMost24Hours() throws {
    #expect(try #require(parse("long haul for 24h")).estimateMinutes == 1440)
    #expect(try #require(parse("long haul for 1440m")).estimateMinutes == 1440)
    for text in ["long haul for 25h", "long haul for 1441 minutes", "long haul for 9999h"] {
        #expect { try Todo(parsing: text, lists: lists) } throws: { ($0 as? HTTPError)?.message == "an estimate is at most 24 hours" }
    }
}

@Test func aBareTimeThatPassedMeansTomorrow() throws {
    let evening = today(at: 19, 41)
    #expect(try #require(parse("call mom 9am", now: evening)).due?.date == today(at: 9, 0, plusDays: 1))
    #expect(try #require(parse("call mom 11pm", now: evening)).due?.date == today(at: 23, 0))
    let night = today(at: 23, 43)
    let midnight = try #require(parse("pay bills 12am", now: night))
    #expect(midnight.title == "pay bills")
    #expect(midnight.due?.date == today(at: 0, 0, plusDays: 1))
    #expect(try #require(parse("call mom today 9am", now: evening)).due?.date == today(at: 9, 0))
}

@Test func aMealWordStaysInTheTitle() throws {
    let dinner = try #require(parse("dinner tonight 9pm", now: today(at: 12, 0)))
    #expect(dinner.title == "dinner")
    #expect(dinner.due?.date == today(at: 21, 0))
    #expect(try #require(parse("book dinner tonight")).title == "book dinner")
    let late = try #require(parse("dinner friday at midnight"))
    #expect(late.title == "dinner")
    #expect(parts(late.due)?.weekday == 7)
    #expect(parts(late.due)?.hour == 0)
}

@Test func aDateRangeWithoutATimeHasNoEstimate() throws {
    let trip = try #require(parse("trip friday to sunday"))
    #expect(trip.title == "trip")
    #expect(trip.estimateMinutes == nil)
}

@Test func aDanglingPrepositionGoesWithTheDate() throws {
    #expect(try #require(parse("call mom at 2pm")).title == "call mom")
    #expect(try #require(parse("ship v2.0 on friday")).title == "ship v2.0")
    #expect(try #require(parse("report by friday")).title == "report")
}

@Test func aListNameCanHaveSpacesAndEmoji() throws {
    let named = lists + [
        TodoList(id: "h1", name: "Home", orderKey: "b"),
        TodoList(id: "h2", name: "Home 🏠", orderKey: "c"),
        TodoList(id: "s1", name: "Side Projects", orderKey: "d"),
    ]
    let longest = try Todo(parsing: "clean gutters @home 🏠 !low", lists: named)
    #expect(longest.listId == "h2")
    #expect(longest.title == "clean gutters")
    #expect(try Todo(parsing: "@HOME clean gutters", lists: named).listId == "h1")
    let spaced = try Todo(parsing: "ship v2 @side projects tomorrow", lists: named)
    #expect(spaced.listId == "s1")
    #expect(spaced.title == "ship v2")
    let partial = try Todo(parsing: "paint @homework", lists: named)
    #expect(partial.listId == "inbox")
    #expect(partial.title == "paint @homework")
}
