import AppIntents
import CoreSpotlight
import Moneta
import os

@MainActor let siriIndex = SiriIndex()

@MainActor final class SiriIndex {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "siri")
    private static let name = "moneta"

    private var known: [String: Int]?
    private var working: Task<Void, Never>?

    func update() {
        guard #available(iOS 27, *), EventStore.fixture == nil, todoStore.status == .loaded, !eventStore.loaded.calendars.isEmpty else { return }
        run { [self] in try await index() }
    }

    func clear() {
        run { [self] in
            known = nil
            try await CSSearchableIndex(name: Self.name).deleteAllSearchableItems()
        }
    }

    private func run(_ job: @escaping @MainActor () async throws -> Void) {
        working = Task { [working] in
            await working?.value
            do { try await job() } catch { Self.log.error("Updating the Siri index failed: \(error.localizedDescription)") }
        }
    }

    @available(iOS 27, *) private func index() async throws {
        let index = CSSearchableIndex(name: Self.name)
        let events = SiriData.indexed.compactMap(eventStore.event).compactMap(SpokenEvent.init)
        let todos = SiriData.openTodos.map(SpokenTodo.init)
        let marks = events.map { ($0.id, [$0.title, "\($0.endDate)", $0.location?.text ?? "", $0.calendar.title].hashValue) }
            + todos.map { ($0.id, [$0.title, "\($0.dueDate?.description ?? "")", $0.list.name].hashValue) }
        let latest = Dictionary(marks) { $1 }
        guard latest != known else { return }
        if known == nil { try await index.deleteAllSearchableItems() }
        let old = known ?? [:], gone = old.keys.filter { latest[$0] == nil }
        known = nil
        try await index.deleteAppEntities(identifiedBy: gone, ofType: SpokenEvent.self)
        try await index.deleteAppEntities(identifiedBy: gone, ofType: SpokenTodo.self)
        try await index.indexAppEntities(events.filter { old[$0.id] != latest[$0.id] })
        try await index.indexAppEntities(todos.filter { old[$0.id] != latest[$0.id] })
        known = latest
    }
}
