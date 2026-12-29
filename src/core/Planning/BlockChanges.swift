public struct BlockChanges: Equatable, Sendable {
    public private(set) var deleted: Set<String> = []
    public private(set) var titles: [String: String] = [:]

    public init() {}

    init(waiting effects: [TodoWrite.Effect]) {
        for effect in effects {
            switch effect {
            case .unblock(let todos): delete(todos.map(\.id))
            case .updateBlocks(let todo, _): rename(todo.id, to: todo.title)
            case .setIssue, .markBlocks: break
            }
        }
    }

    public mutating func delete(_ todos: some Sequence<String>) { deleted.formUnion(todos) }

    public mutating func restore(_ todos: some Sequence<String>) {
        for id in todos {
            deleted.remove(id)
            titles[id] = nil
        }
    }

    public mutating func undo(_ refused: BlockChanges) {
        restore(refused.deleted)
        restore(refused.titles.keys)
    }

    public mutating func rename(_ todo: String, to title: String) { titles[todo] = title }

    public mutating func add(_ waiting: BlockChanges) {
        deleted.formUnion(waiting.deleted)
        titles.merge(waiting.titles) { shown, _ in shown }
    }

    public mutating func settle(_ events: [Event]) {
        guard !titles.isEmpty, !events.isEmpty else { return }
        let old = Set(events.compactMap { event in event.todo.flatMap { titles[$0] == event.summary ? nil : $0 } })
        titles = titles.filter { old.contains($0.key) }
    }

    func applied(to events: [Event]) -> [Event] {
        guard self != BlockChanges() else { return events }
        return events.compactMap { event in
            guard let todo = event.todo else { return event }
            guard !deleted.contains(todo) else { return nil }
            var event = event
            event.summary = titles[todo] ?? event.summary
            return event
        }
    }
}
