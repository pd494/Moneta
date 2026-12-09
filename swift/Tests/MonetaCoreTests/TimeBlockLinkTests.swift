import Foundation
import GRDB
@testable import MonetaCore
import Testing

struct TimeBlockLinkTests {
    static let todo = TodoID("t01JF")!
    static let blockID = EventID("0kfa3r2s9u0000000000000002")!

    @Test func `a Google event with the todo property decodes as a block of that todo`() throws {
        let event = try GoogleFixture.event("event-time-block")

        #expect(event.todo == TodoLink(todo: Self.todo))
        #expect(event.title == "Write report")
        #expect(event.time == GoogleFixture.timed("2026-12-10T13:00:00Z", "2026-12-10T13:50:00Z"))
    }

    @Test func `a block sent to Google carries the todo id in a private extended property`() async throws {
        let harness = try await Harness()
        let todo = try await harness.addTodo("Write report", estimate: .seconds(50 * 60))
        let event = try await harness.block(todo, at: GoogleFixture.instant("2026-12-10T13:00:00Z")).event
        let sent = try #require(harness.fake.performed.compactMap { op -> Event? in
            if case .insert(let inserted, _) = op, inserted.id == event { inserted } else { nil }
        }.last)

        let body = try GoogleFixture.object(GoogleEventWrite.insert(sent).body).mutableCopy() as! NSMutableDictionary
        let properties = try #require((body["extendedProperties"] as? NSDictionary)?["private"] as? NSDictionary)
        #expect(properties["monetaTodoId"] as? String == todo.rawValue)

        body["id"] = Self.blockID.rawValue
        body["extendedProperties"] = ["private": ["monetaTodoId": Self.todo.rawValue]]
        #expect(body == (try GoogleFixture.object(GoogleFixture.data("insert-time-block"))))
        #expect(try GoogleFixture.event(json: GoogleEventWrite.insert(sent).body).todo == TodoLink(todo: todo))
    }

    @Test func `another device pulls the block and sees it linked to the todo`() async throws {
        let harness = try await Harness()
        let todo = try await harness.addTodo("Write report", estimate: nil)
        let event = try await harness.block(todo).event
        let phone = try await harness.otherDevice()
        #expect(try await harness.blocks(of: todo, on: phone).isEmpty)

        try await phone.syncNow()

        let block = try #require(try await harness.blocks(of: todo, on: phone).first)
        #expect(block.event.id == event && block.event.todo == TodoLink(todo: todo) && block.sync == .synced)
        #expect(try await harness.todo(todo, on: phone).nextBlock?.event.id == event)
    }

    @Test func `a block created elsewhere in the provider is found by its link after a sync`() async throws {
        let harness = try await Harness()
        let todo = try await harness.addTodo("Write report", estimate: nil)
        var remote = try Harness.draft(in: Harness.team.id)
        remote.title = "Write report"
        let blockEvent = Event(
            id: EventID.generate(), calendar: Harness.team.id, title: remote.title, time: remote.time, todo: TodoLink(todo: todo)
        )

        harness.fake.deliverRemotely(blockEvent)
        try await harness.moneta.syncNow()

        #expect(try await harness.blocks(of: todo).map(\.event.id) == [blockEvent.id])
    }

    @Test func `the store indexes events by todo id and looks blocks up through that index`() async throws {
        let harness = try await Harness()
        let todo = try await harness.addTodo("Write report", estimate: nil)
        let event = try await harness.block(todo).event
        _ = try await harness.create()

        let (indexed, plan) = try await harness.store.read { reader in
            let indexed = try String.fetchAll(reader.db, sql: "SELECT id FROM remote_event WHERE todo_id = ?", arguments: [todo.rawValue])
            let plan = try Row.fetchAll(reader.db, sql: "EXPLAIN QUERY PLAN SELECT id FROM remote_event WHERE todo_id = ?", arguments: [todo.rawValue])
            return (indexed, plan.map { $0["detail"] as String }.joined(separator: " "))
        }

        #expect(indexed == [event.rawValue])
        #expect(plan.contains("USING INDEX") || plan.contains("USING COVERING INDEX"))
    }
}
