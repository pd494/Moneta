import Foundation
import Testing

@testable import Moneta

let lists = [
    TodoList(id: "inbox", name: "Inbox", orderKey: ""),
    TodoList(id: "w1", name: "Work", orderKey: "a"),
]

private let local = Calendar.gregorian(systemZone)

private func parse(_ text: String, now: Date = .now) async -> Todo? {
    try? await Todo(parsing: text, lists: lists, in: systemZone, now: now)
}

private func newYorkTime(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    Calendar.gregorian(newYork).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func today(at hour: Int, _ minute: Int, plusDays days: Int = 0) -> Date {
    let day = local.date(byAdding: .day, value: days, to: .now)!
    return local.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
}

private func daysFromToday(_ due: Due?) -> Int? {
    due.map { local.dateComponents([.day], from: local.startOfDay(for: .now), to: $0.date(in: systemZone)).day! }
}

private func parts(_ due: Due?) -> DateComponents? {
    due.map { local.dateComponents([.weekday, .hour, .minute], from: $0.date(in: systemZone)) }
}

@Test func aBareAtSignStaysInTheTitle() async throws {
    #expect(try #require(await parse("meet @ noon")).title.contains("@"))
}

@Test func lengthsAcceptHoursAndMinutes() async throws {
    #expect(await parse("deep work for 2h")?.estimateMinutes == 120)
    #expect(await parse("standup for 15 minutes")?.estimateMinutes == 15)
    #expect(await parse("long task FOR 90M")?.estimateMinutes == 90)
}

@Test func anUnknownPriorityStaysInTheTitle() async throws {
    let todo = try #require(await parse("fix bug !urgent"))
    #expect(todo.title == "fix bug !urgent")
    #expect(todo.priority == nil)
}

@Test(arguments: ["!high", "   ", "@work every day", "2pm", "at 2pm", "tomorrow", "tomorrow 9am", "March 9 2037 at 2pm", "friday for 30m", "daily", "every week"])
func aLineWithOnlyADateNeedsATitle(text: String) async {
    await #expect { try await Todo(parsing: text, lists: lists, in: systemZone) } throws: { ($0 as? HTTPError)?.message == "the text needs a title" }
}

@Test func groupsFollowTheDueDay() async throws {
    let now = Date.now
    func day(_ offset: Int) -> Due {
        .day(local.dateComponents([.year, .month, .day], from: local.adding(days: offset, to: now)))
    }
    var todo = Todo(title: "x")
    #expect(todo.group(in: systemZone, on: now) == .noDate)
    todo.due = .at(now)
    #expect(todo.group(in: systemZone, on: now) == .today)
    todo.due = day(-1)
    #expect(todo.group(in: systemZone, on: now) == .yesterday)
    todo.due = day(-2)
    #expect(todo.group(in: systemZone, on: now) == .earlier)
    todo.due = day(-400)
    #expect(todo.group(in: systemZone, on: now) == .earlier)
    todo.due = day(2)
    #expect(todo.group(in: systemZone, on: now) == .later)
    todo.completedAt = now
    #expect(todo.group(in: systemZone, on: now) == .completed)
}

@Test func aDueDayIsACivilDay() async throws {
    let day = DateComponents(year: 2026, month: 3, day: 8)
    let data = try JSONEncoder().encode(Due.day(day))
    #expect(String(decoding: data, as: UTF8.self) == #"{"day":"2026-03-08"}"#)
    for zone in [newYork, TimeZone(identifier: "Asia/Tokyo")!] {
        let decoded = try JSONDecoder().decode(Due.self, from: data)
        #expect(decoded.date(in: zone) == Calendar.gregorian(zone).date(from: day))
    }
}

@Test func aDueOptionIsReadInTheZoneSetBeforeIt() async throws {
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    let time = try await Due(parsing: "Dec 1 2037 5pm", in: tokyo)
    #expect(time.date(in: tokyo) == Calendar.gregorian(tokyo).date(from: DateComponents(year: 2037, month: 12, day: 1, hour: 17)))
    let day = try await Due(parsing: "Dec 2 2037", in: newYork)
    #expect(day.text(in: newYork) == "2037-12-02")
    await #expect(throws: HTTPError.self) { try await Due(parsing: "friday please", in: newYork) }
    await #expect(throws: HTTPError.self) { try await Due(parsing: "someday", in: newYork) }
}

@Test func aDueTimeKeepsItsInstant() async throws {
    let data = Data(#"{"at":1700000000000}"#.utf8)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    #expect(try decoder.decode(Due.self, from: data).date(in: systemZone) == Date(timeIntervalSince1970: 1_700_000_000))
}

@Test func aRecordWithoutOptionalFieldsDecodes() async throws {
    let data = Data(#"{"id":"t-001","title":"Write report","listId":"inbox","orderKey":"a0","due":{"day":"2026-12-09"},"estimateMinutes":45}"#.utf8)
    let todo = try JSONDecoder().decode(Todo.self, from: data)
    #expect(todo.notes == nil)
    #expect(todo.estimateMinutes == 45)
    #expect(todo.parentId == nil)
}

@Test func aRepeatHasTheStoredShape() async throws {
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

@Test func placingAfterAnItemUsesTheGapAfterIt() async throws {
    let items = [("a", key(10)), ("b", key(50)), ("c", key(90))]
    #expect(order(items + [("x", "")], applying: try Todos.orderKeys(placing: ["x"], after: "a", among: items)) == ["a", "x", "b", "c"])
    #expect(order(items, applying: try Todos.orderKeys(placing: ["c"], after: nil, among: items)) == ["c", "a", "b"])
    #expect(order(items, applying: try Todos.orderKeys(placing: ["a"], after: "c", among: items)) == ["b", "c", "a"])
    #expect(try Todos.orderKeys(placing: ["x"], after: "a", among: items).count == 1)
    #expect(throws: HTTPError.self) { try Todos.orderKeys(placing: ["a"], after: "zz", among: items) }
    #expect(try Todos.orderKeys(placing: ["c"], after: nil, among: items).values.allSatisfy { !$0.hasPrefix("-") })
}

@Test func placingAfterAnItemWorksWhenKeysTie() async throws {
    let items = [("a", key(5)), ("b", key(5)), ("c", key(5)), ("d", key(9))]
    #expect(order(items + [("x", "")], applying: try Todos.orderKeys(placing: ["x"], after: "a", among: items)) == ["a", "x", "b", "c", "d"])
    #expect(order(items + [("x", "")], applying: try Todos.orderKeys(placing: ["x"], after: "b", among: items)) == ["a", "b", "x", "c", "d"])
    #expect(order(items + [("x", "")], applying: try Todos.orderKeys(placing: ["x"], after: "c", among: items)) == ["a", "b", "c", "x", "d"])
    #expect(order(items, applying: try Todos.orderKeys(placing: ["c"], after: nil, among: items)) == ["c", "a", "b", "d"])
    #expect(order(items, applying: try Todos.orderKeys(placing: ["a"], after: "b", among: items)) == ["b", "a", "c", "d"])
}

@Test func aKeyThatIsNotANumberGetsTheItemsRekeyed() async throws {
    let items = [("a", "a0"), ("b", key(5)), ("c", key(9))]
    let placed = items + [("x", "")]
    #expect(order(placed, applying: try Todos.orderKeys(placing: ["x"], after: "c", among: items)) == ["b", "c", "x", "a"])
    #expect(order(placed, applying: try Todos.orderKeys(placing: ["x"], after: "a", among: items)) == ["b", "c", "a", "x"])
    #expect(order(placed, applying: try Todos.orderKeys(placing: ["x"], after: nil, among: items)) == ["x", "b", "c", "a"])
    #expect(order(items, applying: try Todos.orderKeys(placing: ["a"], after: "b", among: items)) == ["b", "a", "c"])
}

@Test func placingSeveralItemsKeepsThemTogetherAfterOne() async throws {
    let base = 1 << 62
    let tight = [("a", key(base + 10)), ("b", key(base + 12)), ("c", key(base + 90))]
    let wide = [("a", key(base)), ("b", key(base + 1 << 40)), ("c", key(base + 1 << 41))]
    for items in [tight, wide] {
        let placed = items + [("x", ""), ("y", ""), ("z", "")]
        #expect(order(placed, applying: try Todos.orderKeys(placing: ["x", "y", "z"], after: "a", among: items)) == ["a", "x", "y", "z", "b", "c"])
        #expect(order(placed, applying: try Todos.orderKeys(placing: ["x", "y", "z"], after: nil, among: items)) == ["x", "y", "z", "a", "b", "c"])
        #expect(order(placed, applying: try Todos.orderKeys(placing: ["x", "y", "z"], after: "c", among: items)) == ["a", "b", "c", "x", "y", "z"])
    }
}

@Test func theSameGapSplitsAnyNumberOfTimes() async throws {
    var items: [(id: String, orderKey: String)] = [("first", key(1 << 62)), ("last", key((1 << 62) + 1))]
    var expected = ["first", "last"]
    for step in 0..<200 {
        let id = "n\(step)"
        items.append((id, ""))
        expected.insert(id, at: 1)
        for (moved, key) in try Todos.orderKeys(placing: [id], after: "first", among: items) { items[items.firstIndex { $0.id == moved }!].orderKey = key }
        #expect(order(items, applying: [:]) == expected)
    }
    #expect(Set(items.map(\.orderKey)).count == items.count)
    #expect(items.allSatisfy { $0.orderKey.count == 19 })
}

private func next(_ rule: String, due: Due?, now: Date) throws -> Due {
    try Repeat(rule: rule).next(after: due, in: newYork, now: now)
}

private func newYorkDay(_ year: Int, _ month: Int, _ day: Int) -> Due {
    .day(DateComponents(year: year, month: month, day: day))
}

@Test func aDailyTodoMovesToTomorrow() async throws {
    let due = try next("FREQ=DAILY", due: newYorkDay(2026, 12, 9), now: newYorkTime(2026, 12, 9, 15))
    #expect(due.date(in: newYork) == newYorkTime(2026, 12, 10))
    guard case .day = due else { Issue.record("a due day stayed a due day"); return }
}

@Test func aWeeklyTodoKeepsItsWeekday() async throws {
    let due = try next("FREQ=WEEKLY", due: newYorkDay(2026, 12, 9), now: newYorkTime(2026, 12, 9))
    #expect(due.date(in: newYork) == newYorkTime(2026, 12, 16))
}

@Test func aWeekdayTodoSkipsTheWeekend() async throws {
    let due = try next("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR", due: newYorkDay(2026, 12, 11), now: newYorkTime(2026, 12, 11))
    #expect(due.date(in: newYork) == newYorkTime(2026, 12, 14))
}

@Test func aMonthlyTodoOnThe31stSkipsShortMonths() async throws {
    var due: Due = newYorkDay(2026, 1, 31)
    var seen: [Date] = []
    for _ in 0..<3 {
        due = try next("FREQ=MONTHLY", due: due, now: due.date(in: newYork))
        seen.append(due.date(in: newYork))
    }
    #expect(seen == [newYorkTime(2026, 3, 31), newYorkTime(2026, 5, 31), newYorkTime(2026, 7, 31)])
}

@Test func aMonthlyTodoOnADayOfTheMonth() async throws {
    let due = try next("FREQ=MONTHLY;BYMONTHDAY=1", due: newYorkDay(2026, 12, 1), now: newYorkTime(2026, 12, 1))
    #expect(due.date(in: newYork) == newYorkTime(2027, 1, 1))
}

@Test func aYearlyTodoOnFeb29WaitsForTheNextLeapYear() async throws {
    let due = try next("FREQ=YEARLY", due: newYorkDay(2028, 2, 29), now: newYorkTime(2028, 2, 29))
    #expect(due.date(in: newYork) == newYorkTime(2032, 2, 29))
}

@Test func aDueTimeKeepsItsClockAcrossDST() async throws {
    let spring = try next("FREQ=DAILY", due: .at(newYorkTime(2026, 3, 7, 9, 30)), now: newYorkTime(2026, 3, 7, 8))
    #expect(spring.date(in: newYork) == newYorkTime(2026, 3, 8, 9, 30))
    #expect(spring.date(in: newYork).timeIntervalSince(newYorkTime(2026, 3, 7, 9, 30)) == 23 * 3600)
    let fall = try next("FREQ=DAILY", due: .at(newYorkTime(2026, 10, 31, 9, 30)), now: newYorkTime(2026, 10, 31, 8))
    #expect(fall.date(in: newYork) == newYorkTime(2026, 11, 1, 9, 30))
    #expect(fall.date(in: newYork).timeIntervalSince(newYorkTime(2026, 10, 31, 9, 30)) == 25 * 3600)
}

@Test func aLongPastDueMovesToTheNextOccurrenceAfterToday() async throws {
    let now = newYorkTime(2026, 12, 9, 15)
    #expect(try next("FREQ=DAILY", due: newYorkDay(2020, 1, 1), now: now).date(in: newYork) == newYorkTime(2026, 12, 10))
    #expect(try next("FREQ=WEEKLY", due: newYorkDay(2020, 1, 1), now: now).date(in: newYork) == newYorkTime(2026, 12, 16))
    #expect(try next("FREQ=WEEKLY", due: newYorkDay(2020, 1, 2), now: now).date(in: newYork) == newYorkTime(2026, 12, 10))
    #expect(try next("FREQ=MONTHLY;BYMONTHDAY=15", due: .at(newYorkTime(2020, 1, 15, 8)), now: now).date(in: newYork) == newYorkTime(2026, 12, 15, 8))
    #expect(try next("FREQ=YEARLY", due: newYorkDay(2020, 2, 3), now: now).date(in: newYork) == newYorkTime(2027, 2, 3))
}

@Test func anOverdueTimeMovesToTodayWhileTodaysTimeIsAhead() throws {
    let lastNight = Due.at(newYorkTime(2026, 12, 8, 21))
    let morning = newYorkTime(2026, 12, 9, 8)
    #expect(try next("FREQ=DAILY", due: lastNight, now: morning).date(in: newYork) == newYorkTime(2026, 12, 9, 21))
    let lateNight = newYorkTime(2026, 12, 9, 22)
    #expect(try next("FREQ=DAILY", due: lastNight, now: lateNight).date(in: newYork) == newYorkTime(2026, 12, 10, 21))
    let lastWeek = Due.at(newYorkTime(2026, 12, 2, 21))
    #expect(try next("FREQ=WEEKLY", due: lastWeek, now: morning).date(in: newYork) == newYorkTime(2026, 12, 9, 21))
}

@Test func aFutureDueMovesOnePeriodPastIt() async throws {
    let due = try next("FREQ=WEEKLY", due: newYorkDay(2026, 12, 18), now: newYorkTime(2026, 12, 9))
    #expect(due.date(in: newYork) == newYorkTime(2026, 12, 25))
}

@Test func aTodoWithoutADueRepeatsFromToday() async throws {
    let due = try next("FREQ=WEEKLY", due: nil, now: newYorkTime(2026, 12, 9, 15))
    #expect(due.date(in: newYork) == newYorkTime(2026, 12, 16))
}

@Test func everyOtherWeekSkipsAWeek() async throws {
    let due = newYorkDay(2026, 12, 9)
    #expect(try next("FREQ=WEEKLY;INTERVAL=2", due: due, now: newYorkTime(2026, 12, 9)).date(in: newYork) == newYorkTime(2026, 12, 23))
    #expect(try next("FREQ=WEEKLY;INTERVAL=2", due: due, now: newYorkTime(2026, 12, 20)).date(in: newYork) == newYorkTime(2026, 12, 23))
    #expect(try next("FREQ=WEEKLY;INTERVAL=2", due: due, now: newYorkTime(2026, 12, 24)).date(in: newYork) == newYorkTime(2027, 1, 6))
    #expect(try next("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;INTERVAL=2", due: due, now: newYorkTime(2026, 12, 11)).date(in: newYork) == newYorkTime(2026, 12, 21))
}

@Test func anIntervalCountsDaysMonthsAndYears() async throws {
    #expect(try next("FREQ=DAILY;INTERVAL=3", due: newYorkDay(2026, 12, 9), now: newYorkTime(2026, 12, 9)).date(in: newYork) == newYorkTime(2026, 12, 12))
    #expect(try next("FREQ=MONTHLY;INTERVAL=3", due: newYorkDay(2026, 11, 15), now: newYorkTime(2026, 11, 15)).date(in: newYork) == newYorkTime(2027, 2, 15))
    #expect(try next("FREQ=YEARLY;INTERVAL=2", due: newYorkDay(2026, 3, 4), now: newYorkTime(2026, 3, 4)).date(in: newYork) == newYorkTime(2028, 3, 4))
}

@Test func anInclusiveSearchCanReturnToday() async throws {
    let now = newYorkTime(2026, 12, 9, 15)
    let wednesdays = Repeat(rule: "FREQ=WEEKLY;BYDAY=WE")
    #expect(try wednesdays.next(after: nil, in: newYork, now: now, inclusive: true).date(in: newYork) == newYorkTime(2026, 12, 9))
    #expect(try wednesdays.next(after: nil, in: newYork, now: now).date(in: newYork) == newYorkTime(2026, 12, 16))
}

@Test func aRuleWithoutAFrequencyHasNoNextDay() async {
    #expect(throws: HTTPError.self) { try next("COUNT=3", due: nil, now: .now) }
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
    ("book club every month on the last friday", "book club", "FREQ=MONTHLY;BYDAY=-1FR"),
    ("pay rent every month on the 2nd tuesday", "pay rent", "FREQ=MONTHLY;BYDAY=2TU"),
    ("book club on the second tue of every month", "book club", "FREQ=MONTHLY;BYDAY=2TU"),
])
func repeatPhrasesAreCaptured(text: String, title: String, rule: String) async throws {
    let todo = try #require(await parse(text))
    #expect(todo.title == title)
    #expect(todo.repeat?.rule == rule)
}

@Test func aRepeatingCaptureIsDueOnItsFirstOccurrenceFromToday() async throws {
    let monday = try #require(await parse("trash every monday"))
    guard case .day = monday.due else { Issue.record("due was \(String(describing: monday.due))"); return }
    #expect(local.component(.weekday, from: monday.due!.date(in: systemZone)) == 2)
    #expect((0...6).contains(daysFromToday(monday.due)!))
    let weekday = try #require(await parse("standup every weekday"))
    #expect((2...6).contains(local.component(.weekday, from: weekday.due!.date(in: systemZone))))
    #expect((0...3).contains(daysFromToday(weekday.due)!))
    #expect(daysFromToday(try #require(await parse("stretch daily")).due) == 0)
    #expect(daysFromToday(try #require(await parse("water plants every 2 weeks")).due) == 0)
}

@Test func aMonthlyCaptureIsDueOnTheNextDayOfTheMonth() async throws {
    func rent(on now: Date) async throws -> Due? { try #require(await parse("pay rent every month on the 1st", now: now)).due }
    let dec9 = try #require(local.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 15)))
    let dec1 = try #require(local.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 15)))
    let jan1 = try #require(local.date(from: DateComponents(year: 2027, month: 1, day: 1)))
    let dec1Start = local.startOfDay(for: dec1)
    #expect(try await rent(on: dec9)?.date(in: systemZone) == jan1)
    #expect(try await rent(on: dec1)?.date(in: systemZone) == dec1Start)
}

@Test func aRepeatingCaptureWithATimeKeepsTheClockOnTheRuleDay() async throws {
    let rent = try #require(await parse("pay rent every month on the 1st at 9am"))
    #expect(rent.title == "pay rent")
    let due = try #require(rent.due?.date(in: systemZone))
    #expect(local.component(.day, from: due) == 1)
    #expect(local.component(.hour, from: due) == 9)
    #expect(local.component(.minute, from: due) == 0)
    #expect(due > .now)
    #expect(due < .now.addingTimeInterval(32 * 86400))
    let trash = try #require(await parse("trash every monday at 9am"))
    #expect(trash.title == "trash")
    #expect(local.component(.weekday, from: trash.due!.date(in: systemZone)) == 2)
    #expect(local.component(.hour, from: trash.due!.date(in: systemZone)) == 9)
    #expect(trash.due!.date(in: systemZone) > .now)
}

@Test func anExplicitDateBeatsTheRepeatForTheFirstDue() async throws {
    let todo = try #require(await parse("standup every day tomorrow 9am"))
    #expect(todo.repeat?.rule == "FREQ=DAILY")
    #expect(todo.due?.date(in: systemZone) == today(at: 9, 0, plusDays: 1))
}

@Test func anEstimateIsOneMinuteTo24Hours() async throws {
    try try #require(await parse("long haul for 24h")).validate()
    try try #require(await parse("long haul for 1440m")).validate()
    for text in ["long haul for 25h", "long haul for 1441 minutes", "long haul for 9999h"] {
        let todo = try #require(await parse(text))
        #expect { try todo.validate() } throws: { ($0 as? HTTPError)?.message == "an estimate is 1 minute to 24 hours" }
    }
    for minutes in [0, -30] {
        var todo = Todo(title: "x")
        todo.estimateMinutes = minutes
        #expect(throws: HTTPError.self) { try todo.validate() }
    }
}

@Test func aBareTimeThatPassedMeansTomorrow() async throws {
    let evening = today(at: 19, 41)
    #expect(try #require(await parse("call mom 9am", now: evening)).due?.date(in: systemZone) == today(at: 9, 0, plusDays: 1))
    #expect(try #require(await parse("call mom 11pm", now: evening)).due?.date(in: systemZone) == today(at: 23, 0))
    let night = today(at: 23, 43)
    let midnight = try #require(await parse("pay bills 12am", now: night))
    #expect(midnight.title == "pay bills")
    #expect(midnight.due?.date(in: systemZone) == today(at: 0, 0, plusDays: 1))
    #expect(try #require(await parse("call mom today 9am", now: evening)).due?.date(in: systemZone) == today(at: 9, 0))
}

@Test func aMealWordStaysInTheTitle() async throws {
    let dinner = try #require(await parse("dinner tonight 9pm", now: today(at: 12, 0)))
    #expect(dinner.title == "dinner")
    #expect(dinner.due?.date(in: systemZone) == today(at: 21, 0))
    #expect(try #require(await parse("book dinner tonight")).title == "book dinner")
    let late = try #require(await parse("dinner friday at midnight"))
    #expect(late.title == "dinner")
    #expect(parts(late.due)?.weekday == 7)
    #expect(parts(late.due)?.hour == 0)
}

@Test func aDanglingPrepositionGoesWithTheDate() async throws {
    #expect(try #require(await parse("call mom at 2pm")).title == "call mom")
    #expect(try #require(await parse("ship v2.0 on friday")).title == "ship v2.0")
    #expect(try #require(await parse("report by friday")).title == "report")
}

@Test func aListNameCanHaveSpacesAndEmoji() async throws {
    let named = lists + [
        TodoList(id: "h1", name: "Home", orderKey: "b"),
        TodoList(id: "h2", name: "Home 🏠", orderKey: "c"),
        TodoList(id: "s1", name: "Side Projects", orderKey: "d"),
    ]
    let longest = try await Todo(parsing: "clean gutters @home 🏠 !low", lists: named, in: systemZone)
    #expect(longest.listId == "h2")
    #expect(longest.title == "clean gutters")
    #expect(try await Todo(parsing: "@HOME clean gutters", lists: named, in: systemZone).listId == "h1")
    let spaced = try await Todo(parsing: "ship v2 @side projects tomorrow", lists: named, in: systemZone)
    #expect(spaced.listId == "s1")
    #expect(spaced.title == "ship v2")
    let partial = try await Todo(parsing: "paint @homework", lists: named, in: systemZone)
    #expect(partial.listId == "inbox")
    #expect(partial.title == "paint @homework")
}

@Test func takingAnEditKeepsFieldsTheEditDidNotTouch() {
    var old = Todo(title: "plan trip")
    old.priority = .low
    var new = old
    new.title = "plan the trip"
    new.priority = nil
    var stored = old
    stored.notes = "from another device"
    stored.take(new, over: old)
    #expect(stored.title == "plan the trip")
    #expect(stored.priority == nil)
    #expect(stored.notes == "from another device")
}

@Test func movingToAnotherListLeavesTheParent() {
    var old = Todo(title: "step", listId: "w1")
    old.parentId = "parent"
    var new = old
    new.move(to: "h1")
    var stored = old
    stored.take(new, over: old)
    #expect(stored.listId == "h1")
    #expect(stored.parentId == nil)
}
