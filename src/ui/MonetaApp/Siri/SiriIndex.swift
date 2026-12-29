import AppIntents
import CoreSpotlight
import Moneta
import os

@MainActor let siriIndex = SiriIndex()

@MainActor final class SiriIndex {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "siri")
    private static let name = "moneta"

    private var events: [String: [String]]?
    private var todos: [String: [String]]?
    private var working: Task<Void, Never>?

    func update() {
        guard #available(iOS 27, *), EventStore.fixture == nil else { return }
        run { [self] in
            let index = CSSearchableIndex(name: Self.name)
            if !eventStore.loaded.calendars.isEmpty, await eventStore.finishDrawing() {
                let found = SiriData.indexed.compactMap { eventStore.event($0) }.compactMap { SpokenEvent($0) }
                let old = events
                events = nil
                events = try await Self.save(found, over: old, in: index) { [$0.title, "\($0.startDate)", "\($0.endDate)", "\($0.isAllDay)", $0.location?.text ?? "", $0.calendar.title, "\($0.note, default: "")", "\($0.recurrence, default: "")"] }
            }
            if todoStore.status == .loaded {
                let found = todoStore.openTodos.map { SpokenTodo($0) }
                let old = todos
                todos = nil
                todos = try await Self.save(found, over: old, in: index) { [$0.title, "\($0.dueDate, default: "")", $0.list.name, "\($0.isFlagged, default: "")", "\($0.note, default: "")", "\($0.recurrence, default: "")"] }
            }
        }
    }

    func clear() {
        run { [self] in
            (events, todos) = (nil, nil)
            try await CSSearchableIndex(name: Self.name).deleteAllSearchableItems()
        }
    }

    private func run(_ job: @escaping @MainActor () async throws -> Void) {
        working = Task { [working] in
            await working?.value
            do { try await job() } catch { Self.log.error("Updating the Siri index failed: \(error.localizedDescription)") }
        }
    }

    @available(iOS 27, *)
    private static func save<Entity: IndexedEntity>(_ entities: [Entity], over known: [String: [String]]?, in index: CSSearchableIndex, facts: (Entity) -> [String]) async throws -> [String: [String]] where Entity.ID == String {
        let latest = Dictionary(entities.map { ($0.id, facts($0)) }) { $1 }
        if known == nil { try await index.deleteAppEntities(ofType: Entity.self) }
        let old = known ?? [:], gone = old.keys.filter { latest[$0] == nil }, changed = entities.filter { old[$0.id] != latest[$0.id] }
        if !gone.isEmpty { try await index.deleteAppEntities(identifiedBy: gone, ofType: Entity.self) }
        if !changed.isEmpty { try await index.indexAppEntities(changed) }
        return latest
    }
}
