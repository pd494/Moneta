import Foundation
import MonetaDomain
import Testing

struct TodosDueFilterTests {
    static let zurich = TimeZone(identifier: "Europe/Zurich")!
    static let newYork = TimeZone(identifier: "America/New_York")!
    static let now = try! Date("2026-12-10T21:00:00Z", strategy: .iso8601)

    static func todo(_ due: TodoDue?, done: Bool = false) -> Todo {
        Todo(id: TodoID("t1")!, list: .inbox, order: .middle, title: "Task", due: due, completedAt: done ? now : nil)
    }

    static func instant(_ text: String) -> TodoDue {
        .at(try! Date(text, strategy: .iso8601))
    }

    static func day(_ text: String) -> TodoDue {
        .day(CivilDate(text)!)
    }

    @Test func `a due instant late in the evening is today in New York and tomorrow in Zurich`() {
        let todo = Self.todo(Self.instant("2026-12-10T23:30:00Z"))

        #expect(TodoFilter(due: .today).matches(todo, now: Self.now, zone: Self.newYork))
        #expect(!TodoFilter(due: .today).matches(todo, now: Self.now, zone: Self.zurich))
        #expect(TodoFilter(due: .week).matches(todo, now: Self.now, zone: Self.zurich))
    }

    @Test func `a due day is today wherever it is that day`() {
        let todo = Self.todo(Self.day("2026-12-10"))

        #expect(TodoFilter(due: .today).matches(todo, now: Self.now, zone: Self.newYork))
        #expect(TodoFilter(due: .today).matches(todo, now: Self.now, zone: Self.zurich))
        #expect(!TodoFilter(due: .overdue).matches(todo, now: Self.now, zone: Self.zurich))
    }

    @Test func `overdue compares days by the calendar and instants by the clock`() {
        let yesterday = Self.todo(Self.day("2026-12-09"))
        let anHourAgo = Self.todo(Self.instant("2026-12-10T20:00:00Z"))
        let inAnHour = Self.todo(Self.instant("2026-12-10T22:00:00Z"))

        #expect(TodoFilter(due: .overdue).matches(yesterday, now: Self.now, zone: Self.zurich))
        #expect(TodoFilter(due: .overdue).matches(anHourAgo, now: Self.now, zone: Self.zurich))
        #expect(!TodoFilter(due: .overdue).matches(inAnHour, now: Self.now, zone: Self.zurich))
    }

    @Test func `week covers today and the six days after it`() {
        let filter = TodoFilter(due: .week)

        #expect(filter.matches(Self.todo(Self.day("2026-12-16")), now: Self.now, zone: Self.zurich))
        #expect(!filter.matches(Self.todo(Self.day("2026-12-17")), now: Self.now, zone: Self.zurich))
        #expect(!filter.matches(Self.todo(Self.day("2026-12-09")), now: Self.now, zone: Self.zurich))
    }

    @Test func `undated matches only todos without a due date, and done todos need the done status`() {
        #expect(TodoFilter(due: .undated).matches(Self.todo(nil), now: Self.now, zone: Self.zurich))
        #expect(!TodoFilter(due: .undated).matches(Self.todo(Self.day("2026-12-10")), now: Self.now, zone: Self.zurich))
        #expect(!TodoFilter().matches(Self.todo(nil, done: true), now: Self.now, zone: Self.zurich))
        #expect(TodoFilter(status: .done).matches(Self.todo(nil, done: true), now: Self.now, zone: Self.zurich))
    }
}
