import Foundation
@testable import MonetaCore
import Testing

struct TodosSyncTests {
    @Test func `a pending edit wins per field until the backend acknowledges it`() async throws {
        let harness = try await Harness()
        let id = try await harness.addTodo("Report")
        let other = try await harness.otherDevice()
        try await other.syncNow()
        try await other.send(.todo(.edit(id) { todo in
            todo.title = "Report (other)"
            todo.notes = "from the other device"
        }))

        harness.fake.failNext(.transient)
        try await harness.moneta.send(.todo(.edit(id) { $0.title = "Report (mine)" }))
        try await harness.moneta.syncNow()

        let pending = try await harness.todo(id)
        #expect(pending.todo.title == "Report (mine)" && pending.todo.notes == "from the other device" && pending.sync == .pending)

        harness.clock.advance(60)
        try await harness.moneta.syncNow()
        try await other.syncNow()

        let mine = try await harness.todo(id)
        #expect(mine.todo.title == "Report (mine)" && mine.todo.notes == "from the other device" && mine.sync == .synced)
        #expect(try await harness.todo(id, on: other).todo.title == "Report (mine)")
    }

    @Test func `a patch sent again after a lost reply is applied once`() async throws {
        let harness = try await Harness()
        harness.fake.failNext(.crashAfterApply)
        let id = try await harness.addTodo("Water plants")
        #expect(try await harness.todo(id).sync == .pending)

        harness.clock.advance(60)
        try await harness.moneta.syncNow()

        #expect(try await harness.todo(id).sync == .synced)
        #expect(try await harness.backendRecords().map(\.seq) == [1])
        #expect(try await harness.outbox().isEmpty)
    }

    @Test func `a pull fetches only the records changed since the last pull`() async throws {
        let harness = try await Harness()
        let first = try await harness.addTodo("One")
        try await harness.addTodo("Two")
        let other = try await harness.otherDevice()
        #expect(try await other.syncNow().pulled == 2)

        try await harness.moneta.send(.todo(.complete(first)))

        #expect(try await other.syncNow().pulled == 1)
        #expect(try await harness.titles(TodoFilter(), on: other) == ["Two"])
    }

    @Test func `a resync replaces the pulled records and keeps pending writes`() async throws {
        let harness = try await Harness()
        let kept = try await harness.addTodo("Kept")
        let gone = try await harness.addTodo("Gone")
        try await harness.moneta.syncNow()
        let other = try await harness.otherDevice()
        try await other.syncNow()
        try await other.send(.todo(.delete(gone)))
        harness.fake.collectRecordTombstones()

        harness.fake.failNext(.transient)
        try await harness.moneta.send(.todo(.edit(kept) { $0.title = "Kept (edited)" }))
        try await harness.moneta.syncNow()

        #expect(try await harness.titles() == ["Kept (edited)"])
        #expect(try await harness.outbox().count == 1)
        harness.clock.advance(60)
        try await harness.moneta.syncNow()
        #expect(try await harness.todos().map(\.sync) == [.synced])
    }

    @Test func `todos sync through the backend when the calendar account cannot connect`() async throws {
        let stub = StubBackend { request in
            switch request.url.path() {
            case "/v1/me": (200, GoogleAccountWiringTests.me("microsoft"))
            case "/v1/records/patches": (200, Self.acks(request))
            case "/v1/records": (200, #"{"seq":1,"records":[]}"#)
            default: (500, "")
            }
        }
        let service = AccountService(client: stub.client(), presenter: ScriptedPresenter { $0 })
        let moneta = await Moneta.open(store: try Store(file: nil), accountService: service)

        try await moneta.send(.todo(.create(TodoDraft(title: "Pay rent"))))
        #expect(await moneta.todos().first { _ in true }?.map(\.sync) == [.synced])
        await #expect(throws: MonetaError.unsupported(.microsoftCalendars)) { try await moneta.syncNow() }

        #expect(stub.requests.map { "\($0.method) \($0.url.path())" }.filter { $0.contains("records") } == [
            "POST /v1/records/patches", "GET /v1/records",
        ])
    }

    static func acks(_ request: RecordedRequest) -> String {
        let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: [[String: Any]]]
        let acks = (body?["patches"] ?? []).map { #"{"patchId":"\#($0["patchId"]!)","seq":1}"# }
        return #"{"acks":[\#(acks.joined(separator: ","))]}"#
    }
}
