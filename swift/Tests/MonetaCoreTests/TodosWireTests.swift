import Foundation
@testable import MonetaCore
import Testing

struct TodosWireTests {
    static let patchRequest = #"""
    { "patches": [
      { "patchId": "p-002", "kind": "todo", "id": "t-001",
        "set": { "title": "Write report", "listId": "inbox", "orderKey": "a0", "due": { "day": "2026-12-09" }, "estimateMinutes": 45 } },
      { "patchId": "p-004", "kind": "todo", "id": "t-002", "delete": true }
    ] }
    """#

    static let changesResponse = #"""
    { "seq": 4, "records": [
      { "kind": "list", "id": "inbox", "body": { "name": "Inbox", "orderKey": "a0" }, "seq": 1, "deletedAt": null },
      { "kind": "todo", "id": "t-001", "seq": 2, "deletedAt": null,
        "body": { "title": "Write report", "listId": "inbox", "orderKey": "a0", "due": { "day": "2026-12-09" }, "estimateMinutes": 45 } },
      { "kind": "todo", "id": "t-002", "body": {}, "seq": 4, "deletedAt": 1700000000000 }
    ] }
    """#

    struct Patches: Codable { let patches: [RecordPatch] }

    @Test func `patches decode from and encode to the backend fixture shape`() throws {
        let decoded = try JSONDecoder().decode(Patches.self, from: Data(Self.patchRequest.utf8))
        let reencoded = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(decoded))

        #expect(decoded.patches.map(\.record) == [RecordKey(kind: .todo, id: "t-001"), RecordKey(kind: .todo, id: "t-002")])
        #expect(decoded.patches[1].change == .delete)
        #expect(reencoded == (try JSONDecoder().decode(JSONValue.self, from: Data(Self.patchRequest.utf8))))
    }

    @Test func `a changes response decodes into todos and tombstones`() throws {
        let changes = try JSONDecoder().decode(RecordChanges.self, from: Data(Self.changesResponse.utf8))
        let todo = try #require(Todo(TodoID("t-001")!, body: changes.records[1].body))

        #expect(changes.seq == 4 && changes.records.map(\.deletedAt) == [nil, nil, 1_700_000_000_000])
        #expect(todo.due == .day(CivilDate("2026-12-09")!) && todo.estimate == .seconds(45 * 60) && todo.order == OrderKey("a0"))
        #expect(TodoList(TodoListID("inbox")!, body: changes.records[0].body)?.name == "Inbox")
    }
}
