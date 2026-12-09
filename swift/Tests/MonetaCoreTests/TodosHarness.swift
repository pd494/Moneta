import Foundation
@testable import MonetaCore
import Testing

extension Harness {
    func otherDevice() async throws -> Moneta {
        try await Moneta.open(store: Store(file: nil), provider: fake, records: fake, clock: clock.sync)
    }

    @discardableResult
    func addTodo(_ title: String, in list: TodoListID? = nil, on device: Moneta? = nil) async throws -> TodoID {
        var draft = TodoDraft(title: title)
        draft.list = list
        let receipt = try await (device ?? moneta).send(.todo(.create(draft)))
        return try #require(receipt.created.lazy.compactMap { if case .todo(let id) = $0 { id } else { nil } }.first)
    }

    func addList(_ name: String) async throws -> TodoListID {
        try await moneta.send(.list(.create(name: name)))
        return try #require(await lists().first { $0.name == name }?.id)
    }

    func todos(_ filter: TodoFilter = TodoFilter(status: .all), on device: Moneta? = nil) async throws -> [TodoItem] {
        try #require(await (device ?? moneta).todos(filter).first { _ in true })
    }

    func titles(_ filter: TodoFilter = TodoFilter(status: .all), on device: Moneta? = nil) async throws -> [String] {
        try await todos(filter, on: device).map(\.todo.title)
    }

    func todo(_ id: TodoID, on device: Moneta? = nil) async throws -> TodoItem {
        try #require(await todos(on: device).first { $0.id == id })
    }

    func lists() async throws -> [TodoList] {
        try #require(await moneta.lists().first { _ in true })
    }

    func backendRecords() async throws -> [BackendRecord] {
        guard case .changes(let changes) = try await fake.records(since: 0) else { throw MonetaError.backend("resync") }
        return changes.records
    }

    func backendBody(of id: TodoID) async throws -> RecordBody? {
        try await backendRecords().first { $0.key == .todo(id) }?.body
    }
}
