import Foundation
@testable import MonetaCore
import Testing

extension Harness {
    @discardableResult
    func block(
        _ todo: TodoID, at start: Date = Harness.tenth, length: Duration? = nil, in calendar: CalendarID = Harness.team.id,
        on device: Moneta? = nil
    ) async throws -> (receipt: Receipt, event: EventID) {
        let receipt = try await (device ?? moneta).send(.todo(.timeBlock(todo, calendar: calendar, start: start, length: length)))
        let event = try #require(receipt.created.lazy.compactMap { if case .event(let id) = $0 { id } else { nil } }.first)
        return (receipt, event)
    }

    func blocks(of todo: TodoID, on device: Moneta? = nil) async throws -> [Occurrence] {
        try #require(await (device ?? moneta).blocks(of: todo).first { _ in true })
    }

    func addTodo(_ title: String, estimate: Duration?, notes: String? = nil) async throws -> TodoID {
        var draft = TodoDraft(title: title)
        draft.estimate = estimate
        draft.notes = notes
        let receipt = try await moneta.send(.todo(.create(draft)))
        return try #require(receipt.created.lazy.compactMap { if case .todo(let id) = $0 { id } else { nil } }.first)
    }
}

struct TimeBlockPlanningTests {
    struct LengthCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let estimate: Duration?
        let length: Duration?
        let minutes: Int
    }

    static let lengthCases = [
        LengthCase(testDescription: "an explicit length beats the estimate", estimate: .seconds(50 * 60), length: .seconds(20 * 60), minutes: 20),
        LengthCase(testDescription: "the estimate is used without a length", estimate: .seconds(50 * 60), length: nil, minutes: 50),
        LengthCase(testDescription: "30 minutes is used with neither", estimate: nil, length: nil, minutes: 30),
    ]

    @Test(arguments: lengthCases)
    func `a block takes its length from the length, then the estimate, then the default`(example: LengthCase) async throws {
        let harness = try await Harness()
        let todo = try await harness.addTodo("Write report", estimate: example.estimate)

        let (_, event) = try await harness.block(todo, length: example.length)

        let block = try #require(try await harness.blocks(of: todo).first { $0.event.id == event })
        #expect(block.time == .timed(try TimedRange(
            start: Harness.tenth, end: Harness.tenth + Double(example.minutes * 60), zone: Harness.zurich
        )))
    }

    @Test func `a block is an event in the chosen calendar with the todo's title, notes and link`() async throws {
        let harness = try await Harness()
        let todo = try await harness.addTodo("Write report", estimate: nil, notes: "Q4 numbers")

        let (_, event) = try await harness.block(todo)

        let stored = try #require(harness.fake.event(event))
        #expect(stored.title == "Write report" && stored.notes == "Q4 numbers" && stored.calendar == Harness.team.id)
        #expect(stored.todo == TodoLink(todo: todo))
        #expect(stored.attendees.isEmpty)
        let block = try #require(try await harness.blocks(of: todo).first)
        #expect(block.event.id == event && block.sync == .synced && block.calendar.name == "Team")
    }

    @Test func `undo deletes the block and keeps the todo`() async throws {
        let harness = try await Harness()
        let todo = try await harness.addTodo("Write report", estimate: nil)
        let (receipt, event) = try await harness.block(todo)
        #expect(receipt.canUndo)

        try await harness.moneta.send(.undo(receipt.id))

        #expect(harness.fake.event(event) == nil)
        #expect(try await harness.blocks(of: todo).isEmpty)
        #expect(try await harness.titles() == ["Write report"])
    }

    @Test func `a todo can have several blocks, listed by start, and its next block is the first not over`() async throws {
        let harness = try await Harness()
        let todo = try await harness.addTodo("Write report", estimate: .seconds(30 * 60))
        let later = try await harness.block(todo, at: Harness.tenth + 7200).event
        let sooner = try await harness.block(todo, at: Harness.tenth + 3600).event

        #expect(try await harness.blocks(of: todo).map(\.event.id) == [sooner, later])
        #expect(try await harness.todo(todo).nextBlock?.event.id == sooner)

        harness.clock.advance(3600 + 1800)
        #expect(try await harness.todo(todo).nextBlock?.event.id == later)

        harness.clock.advance(7200)
        #expect(try await harness.todo(todo).nextBlock == nil)
        #expect(try await harness.blocks(of: todo).count == 2)
    }

    @Test func `blocks belong to their own todo`() async throws {
        let harness = try await Harness()
        let report = try await harness.addTodo("Write report", estimate: nil)
        let milk = try await harness.addTodo("Buy milk", estimate: nil)
        let milkBlock = try await harness.block(milk).event
        try await harness.block(report, at: Harness.tenth + 3600)

        #expect(try await harness.blocks(of: milk).map(\.event.id) == [milkBlock])
        #expect(try await harness.blocks(of: report).count == 1)
    }

    @Test func `completing a todo leaves its blocks as they are`() async throws {
        let harness = try await Harness()
        let todo = try await harness.addTodo("Write report", estimate: nil)
        let event = try await harness.block(todo).event
        let before = try #require(harness.fake.event(event))
        let performed = harness.fake.performed.count

        try await harness.moneta.send(.todo(.complete(todo)))

        #expect(harness.fake.event(event) == before)
        #expect(harness.fake.performed.count == performed)
        #expect(try await harness.blocks(of: todo).map(\.event.id) == [event])
        #expect(try await harness.todo(todo).isDone)
    }

    @Test func `a block waiting to be sent shows as pending with its link`() async throws {
        let harness = try await Harness()
        let todo = try await harness.addTodo("Write report", estimate: nil)
        harness.fake.failNext(.transient)

        let event = try await harness.block(todo).event

        let block = try #require(try await harness.blocks(of: todo).first)
        #expect(block.event.id == event && block.sync == .pending)
        #expect(try await harness.todo(todo).nextBlock?.sync == .pending)
    }

    @Test func `a block is refused for an unknown todo, a read-only calendar and a length that is not whole minutes`() async throws {
        let holidays = CalendarEntry(
            id: CalendarID(account: FakeCalendarProvider.account, remote: "holidays"), name: "Holidays", timeZone: Harness.zurich,
            access: .reader, isPrimary: false
        )
        let fake = try FakeCalendarProvider(file: nil, calendars: [FakeCalendarProvider.primary, holidays])
        let moneta = try await Moneta.open(store: Store(file: nil), provider: fake, records: fake)
        let created = try await moneta.send(.todo(.create(TodoDraft(title: "Write report"))))
        let todo = try #require(created.created.lazy.compactMap { if case .todo(let id) = $0 { id } else { nil } }.first)
        let primary = FakeCalendarProvider.primary.id

        await #expect(throws: MonetaError.calendarIsReadOnly(holidays.id)) {
            try await moneta.send(.todo(.timeBlock(todo, calendar: holidays.id, start: Harness.tenth, length: nil)))
        }
        await #expect(throws: MonetaError.invalidTodo(.estimateOutOfRange(minutes: 0))) {
            try await moneta.send(.todo(.timeBlock(todo, calendar: primary, start: Harness.tenth, length: .seconds(30))))
        }
        let missing = TodoID("nothere")!
        await #expect(throws: MonetaError.todoNotFound(missing)) {
            try await moneta.send(.todo(.timeBlock(missing, calendar: primary, start: Harness.tenth, length: nil)))
        }
        #expect(fake.performed.isEmpty)
    }
}
