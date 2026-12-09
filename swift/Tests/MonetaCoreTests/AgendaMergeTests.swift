import Foundation
@testable import MonetaCore
import Testing

struct AgendaMergeTests {
    static let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    static let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
    static let range = DateInterval(start: try! Date("2026-12-09T00:00:00Z", strategy: .iso8601), duration: 5 * 86_400)

    func instant(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }

    func addTodo(_ harness: Harness, _ title: String, due: TodoDue?, done: Bool = false) async throws -> TodoID {
        var draft = TodoDraft(title: title)
        draft.due = due
        let receipt = try await harness.moneta.send(.todo(.create(draft)))
        let id = try #require(receipt.created.lazy.compactMap { if case .todo(let id) = $0 { id } else { nil } }.first)
        if done { try await harness.moneta.send(.todo(.complete(id))) }
        return id
    }

    func addEvent(_ harness: Harness, _ title: String, _ time: EventTime) async throws {
        var draft = try Harness.draft()
        draft.title = title
        draft.time = time
        _ = try await harness.create(draft)
    }

    func titles(_ harness: Harness, zone: TimeZone, range: DateInterval = AgendaMergeTests.range) async throws -> [String] {
        let agenda = try await harness.store.read { try $0.agenda(in: range, zone: zone, now: harness.clock.now) }
        return agenda.entries(in: zone).map {
            switch $0 {
            case .event(let occurrence): "event \(occurrence.event.title)"
            case .todo(let item): "todo \(item.todo.title)"
            }
        }
    }

    @Test func `events and due todos merge in time order across days`() async throws {
        let harness = try await Harness()
        try await addEvent(harness, "Standup", .timed(try TimedRange(start: instant("2026-12-10T08:00:00Z"), end: instant("2026-12-10T08:15:00Z"), zone: Harness.zurich)))
        try await addEvent(harness, "Dinner", .timed(try TimedRange(start: instant("2026-12-11T18:00:00Z"), end: instant("2026-12-11T19:00:00Z"), zone: Harness.zurich)))
        _ = try await addTodo(harness, "Send invoice", due: .at(instant("2026-12-10T12:00:00Z")))
        _ = try await addTodo(harness, "Call bank", due: .day(CivilDate("2026-12-11")!))

        #expect(try await titles(harness, zone: Harness.zurich) == ["event Standup", "todo Send invoice", "todo Call bank", "event Dinner"])
    }

    @Test func `a day todo sits at the top of its day and a timed todo at its time`() async throws {
        let harness = try await Harness()
        let day = CivilDate("2026-12-10")!
        try await addEvent(harness, "Holiday", .allDay(DayRange(day: day)))
        try await addEvent(harness, "Early run", .timed(try TimedRange(start: instant("2026-12-10T05:00:00Z"), end: instant("2026-12-10T06:00:00Z"), zone: Harness.zurich)))
        _ = try await addTodo(harness, "Plan the day", due: .day(day))
        _ = try await addTodo(harness, "Pay rent", due: .at(instant("2026-12-10T05:00:00Z")))

        let order = try await titles(harness, zone: Harness.zurich)

        #expect(order.prefix(2) == ["todo Plan the day", "event Holiday"])
        #expect(order.suffix(2) == ["event Early run", "todo Pay rent"])
    }

    @Test func `a day todo falls on its day in the viewer's time zone`() async throws {
        let harness = try await Harness()
        try await addEvent(harness, "Late call", .timed(try TimedRange(start: instant("2026-12-10T20:00:00Z"), end: instant("2026-12-10T21:00:00Z"), zone: Harness.zurich)))
        _ = try await addTodo(harness, "Pack", due: .day(CivilDate("2026-12-11")!))

        #expect(try await titles(harness, zone: Self.tokyo) == ["todo Pack", "event Late call"])
        #expect(try await titles(harness, zone: Self.losAngeles) == ["event Late call", "todo Pack"])
    }

    @Test func `a day todo is in the window when its day starts inside the window in that zone`() async throws {
        let harness = try await Harness()
        _ = try await addTodo(harness, "Pack", due: .day(CivilDate("2026-12-11")!))
        let tokyoDay = DateInterval(start: try instant("2026-12-10T15:00:00Z"), duration: 3600)
        let losAngelesDay = DateInterval(start: try instant("2026-12-10T15:00:00Z"), duration: 3600)

        #expect(try await titles(harness, zone: Self.tokyo, range: tokyoDay) == ["todo Pack"])
        #expect(try await titles(harness, zone: Self.losAngeles, range: losAngelesDay).isEmpty)
    }

    @Test func `done todos and todos due outside the window are left out`() async throws {
        let harness = try await Harness()
        _ = try await addTodo(harness, "Finished", due: .day(CivilDate("2026-12-10")!), done: true)
        _ = try await addTodo(harness, "Next month", due: .day(CivilDate("2027-01-10")!))
        _ = try await addTodo(harness, "No date", due: nil)
        _ = try await addTodo(harness, "Open", due: .day(CivilDate("2026-12-10")!))

        #expect(try await titles(harness, zone: Harness.zurich) == ["todo Open"])
    }

    @Test func `a block shows as an event marked with its todo, next to the todo itself`() async throws {
        let harness = try await Harness()
        let todo = try await addTodo(harness, "Write report", due: .at(instant("2026-12-10T16:00:00Z")))
        let event = try await harness.block(todo, at: instant("2026-12-10T13:00:00Z"), length: .seconds(50 * 60)).event

        let agenda = try await harness.store.read { try $0.agenda(in: Self.range, zone: Harness.zurich, now: harness.clock.now) }
        let entries = agenda.entries(in: Harness.zurich)

        #expect(entries.map(\.blockOf) == [todo, nil])
        guard case .event(let block) = entries[0], case .todo(let item) = entries[1] else {
            Issue.record("expected the block first, then the todo")
            return
        }
        #expect(block.event.id == event && item.id == todo && item.nextBlock?.event.id == event)
    }

    @Test func `a pending block is in the merged agenda before it reaches the provider`() async throws {
        let harness = try await Harness()
        let todo = try await addTodo(harness, "Write report", due: nil)
        harness.fake.failNext(.transient)
        try await harness.block(todo, at: instant("2026-12-10T13:00:00Z"))

        let agenda = try await harness.agenda(Self.range)

        #expect(agenda.map(\.event.title) == ["Write report"])
        #expect(agenda.first?.sync == .pending && agenda.first?.event.todo == TodoLink(todo: todo))
    }
}
