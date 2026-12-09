import Foundation
@testable import MonetaCore
import Testing

struct TodosRecordsBackendTests {
    static let todo = RecordKey(kind: .todo, id: "t-001")

    static func title(_ patchID: String, _ title: String) -> RecordPatch {
        RecordPatch(patchID: patchID, record: todo, change: .set(["title": .string(title)]))
    }

    @Test func `the fake backend applies a resent patch once and asks for a resync below its floor`() async throws {
        let fake = try FakeCalendarProvider(file: nil)

        #expect(try await fake.apply([Self.title("p1", "One")]) == ["p1": 1])
        #expect(try await fake.apply([Self.title("p1", "One"), Self.title("p2", "Two")]) == ["p1": 1, "p2": 2])
        #expect(try await fake.records(since: 1) == .changes(RecordChanges(seq: 2, records: [
            BackendRecord(Self.todo, body: ["title": .string("Two")], seq: 2, deletedAt: nil),
        ])))

        _ = try await fake.apply([RecordPatch(patchID: "p3", record: Self.todo, change: .delete)])
        fake.collectRecordTombstones()

        #expect(try await fake.records(since: 2) == .resync)
        #expect(try await fake.records(since: 0) == .changes(RecordChanges(seq: 3, records: [])))
    }

    @Test func `the backend client posts patches and reads changes since a seq`() async throws {
        let stub = StubBackend { request in
            request.method == "POST" ? (200, #"{"acks":[{"patchId":"p1","seq":7}]}"#) : (200, #"{"resync":true}"#)
        }
        let client = stub.client()

        #expect(try await client.apply([Self.title("p1", "One")]) == ["p1": 7])
        #expect(try await client.records(since: 3) == .resync)
        #expect(stub.requests.map { "\($0.method) \($0.url.path())?\($0.url.query() ?? "")" } == [
            "POST /v1/records/patches?", "GET /v1/records?since=3",
        ])
        #expect(String(decoding: stub.requests[0].body, as: UTF8.self).contains(#""patchId":"p1""#))
    }
}
