import Foundation
import os

private let log = Logger(subsystem: "app.moneta", category: "to-do lock")

actor TodoLock {
    private struct Status: Decodable {
        let id: String?
        let readable: Int
    }

    private struct Held {
        let person: String
        let key: TodoKey
        var readable: Int
    }

    private static let path = "v1/todo-key"
    private static let fields: [String: Set<String>] = [
        "todo": ["title", "notes", "due", "deadline", "estimateMinutes", "priority", "completedAt", "repeat", "source"],
        "list": ["name", "look"],
    ]
    static let refusal = "locked"
    static let missingKey = HTTPError(423, "the to-dos are locked: enter the recovery code", reason: "missingKey")

    private let backend: Backend
    private let makesKey: Bool
    private var held: Held?

    init(backend: Backend, makesKey: Bool) {
        self.backend = backend
        self.makesKey = makesKey
    }

    var hasReadable: Bool { (held?.readable ?? 0) > 0 }

    func key() async throws -> TodoKey? {
        let person = try await backend.person()
        if let held, held.person == person { return held.key }
        var status = try await self.status(for: person)
        if status.id == nil, makesKey {
            let key = TodoKey()
            try await save(key, for: person)
            status = try await backend.request("POST", Self.path, body: ["id": .string(key.id)], for: person, as: Status.self)
        }
        guard let id = status.id else { return nil }
        guard let code = try await store(id, for: person).read(), let key = TodoKey(code: code), key.id == id else { throw Self.missingKey }
        held = Held(person: person, key: key, readable: status.readable)
        return key
    }

    func unlock(with code: String) async throws {
        let person = try await backend.person()
        guard let id = try await status(for: person).id else { return }
        guard let key = TodoKey(code: code), key.id == id else { throw HTTPError(400, "this is not the recovery code of these to-dos") }
        try await save(key, for: person)
    }

    func startOver() async throws {
        let person = try await backend.person()
        if let id = try await status(for: person).id {
            _ = try await backend.request("DELETE", Self.path + "/" + id, for: person, as: JSON?.self)
        }
        held = nil
    }

    func forget() { held = nil }

    private func status(for person: String) async throws -> Status {
        try await backend.request("GET", Self.path, for: person, as: Status.self)
    }

    func madeUnreadable() { held?.readable = 0 }

    nonisolated static func locked(_ patch: JSON, with key: TodoKey) throws -> JSON {
        guard case .object(var parts) = patch, case .object(let set)? = parts["set"], let place = place(of: patch) else { return patch }
        parts["set"] = .object(try locked(set, at: place, with: key))
        return .object(parts)
    }

    nonisolated static func conversion(of record: TodoRecord, with key: TodoKey) throws -> JSON? {
        guard case .object(let body) = record.body, let names = fields[record.kind] else { return nil }
        let readable = body.filter { names.contains($0.key) && $0.value["locked"] == nil }
        if readable.isEmpty { return nil }
        let set = try locked(readable, at: (record.kind, record.id), with: key)
        return ["patchId": .string(UUID().uuidString), "kind": .string(record.kind), "id": .string(record.id), "convert": .bool(true), "set": .object(set)]
    }

    nonisolated static func unlocked(_ record: TodoRecord, with key: TodoKey) -> TodoRecord? {
        guard case .object(let body) = record.body, let names = fields[record.kind] else { return record }
        do {
            var open = body
            for (name, value) in body where names.contains(name) { open[name] = try key.unlock(value, at: "\(record.kind)/\(record.id)/\(name)") }
            return TodoRecord(kind: record.kind, id: record.id, body: .object(open), seq: record.seq, deletedAt: record.deletedAt)
        } catch {
            log.error("Skipped the \(record.kind) \(record.id), which this key does not open")
            return nil
        }
    }

    private nonisolated static func locked(_ set: [String: JSON], at place: (kind: String, id: String), with key: TodoKey) throws -> [String: JSON] {
        var set = set
        for (name, value) in set where fields[place.kind]?.contains(name) == true { set[name] = try key.lock(value, at: "\(place.kind)/\(place.id)/\(name)") }
        return set
    }

    private nonisolated static func place(of patch: JSON) -> (kind: String, id: String)? {
        guard let kind = patch["kind"]?.string, let id = patch["id"]?.string else { return nil }
        return (kind, id)
    }

    private func save(_ key: TodoKey, for person: String) async throws {
        let store = await store(key.id, for: person)
        try store.save(key.code)
        guard try store.read() == key.code else { throw HTTPError(500, "the to-do key could not be saved") }
    }

    private func store(_ id: String, for person: String) async -> SessionStore {
        await backend.syncedStore(named: "todoKey.\(person).\(id)")
    }
}
