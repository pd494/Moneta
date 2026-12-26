import Moneta
import SwiftUI
import os

@MainActor let todoStore = TodoStore()

extension Todo {
    var blockLength: TimeInterval { TimeInterval(blockMinutes * 60) }
}

@MainActor @Observable final class TodoStore {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "todos")

    struct Carried {
        let todo: Todo
        let origin: CGPoint
        var start: Date?
        var slot = CGRect.zero
        var category: String?
    }

    struct Dropped: Identifiable {
        enum Place {
            case slot(CalendarEvent), category, home
        }

        let id = UUID()
        let todo: Todo
        let finger: CGPoint
        let place: Place
        let frame: CGRect
    }

    enum Status {
        case loading, loaded, failed
    }

    private(set) var todos: [Todo] = []
    var carried: Carried? { didSet { if carried == nil { finger = nil } } }
    var finger: CGPoint?
    var dropped: Dropped?
    var selected = Category.all.id
    @ObservationIgnored var tabs: [String: CGRect] = [:]
    private(set) var lists: [Category] = []
    private var finished: [String: Bool] = [:]
    private(set) var status = Status.loading
    @ObservationIgnored private var saving = 0
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var stale = false
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var last: Task<Void, Never>?

    var categories: [Category] {
        [.all] + lists + Set(todos.compactMap(\.provider)).sorted().map(Category.provider)
    }

    var category: Category { categories.first { $0.id == selected } ?? .all }
    var shown: [Todo] { todos.filter(category.holds) }

    func open(in category: Category) -> Int { todos.count { !isDone($0) && category.holds($0) } }

    func category(of todo: Todo) -> Category? {
        lists.first { $0.list == todo.listId } ?? todo.provider.map(Category.provider)
    }

    func category(at point: CGPoint, for todo: Todo) -> String? {
        categories.first { category in
            category.provider == nil && home(category) != todo.listId && tabs[category.id]?.contains(point) == true
        }?.id
    }

    private func home(_ category: Category) -> String { category.list ?? "inbox" }

    func isDone(_ todo: Todo) -> Bool { finished[todo.id] ?? (todo.completedAt != nil) }

    func load() async {
        guard EventStore.fixture == nil else { return status = .loaded }
        guard saving == 0 else { return stale = true }
        if status == .failed { status = .loading }
        stale = false
        let started = session, before = changes
        do {
            let loaded = try await moneta.todos.everything()
            guard session == started else { return }
            guard changes == before else { return await load() }
            let today = Calendar.current.startOfDay(for: .now)
            lists = loaded.lists.filter { $0.id != "inbox" }.enumerated().map { .list(id: $1.id, name: $1.name, index: $0) }
            todos = loaded.todos.filter { $0.completedAt.map { $0 >= today } ?? true }.reversed()
            finished = [:]
            status = .loaded
        } catch {
            if session == started, status == .loading { status = .failed }
            Self.log.error("Loading to-dos failed: \(error.localizedDescription)")
        }
    }

    func add(_ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if category.provider != nil { selected = Category.all.id }
        let todo = Todo(title: title, listId: home(category))
        withAnimation(.spring(duration: 0.3)) { todos.insert(todo, at: 0) }
        save(failure: "Couldn't add the to-do.") {
            try await moneta.todos.add(todo)
        } saved: { _ in
        } undo: { [self] in
            todos.removeAll { $0.id == todo.id }
        }
    }

    func toggle(_ todo: Todo) {
        let done = !isDone(todo)
        finished[todo.id] = done
        save(failure: "Couldn't save the to-do.") {
            if done {
                return try await moneta.todos.complete(todo.id, in: .current)
            } else {
                return try await moneta.todos.reopen(todo)
            }
        } saved: { [self] saved in
            guard done == (saved.completedAt != nil), let index = todos.firstIndex(where: { $0.id == saved.id }) else { return }
            todos[index] = saved
        } undo: { [self] in
            if saving == 1 { finished[todo.id] = nil }
        }
    }

    func move(_ todo: Todo, to id: String) {
        guard let category = categories.first(where: { $0.id == id }), let index = todos.firstIndex(where: { $0.id == todo.id }) else { return }
        let list = home(category)
        var moved = todos[index]
        moved.move(to: list)
        withAnimation(.spring(duration: 0.3)) { todos[index] = moved }
        save(failure: "Couldn't move the to-do.") {
            try await moneta.todos.move(todo.id, to: list)
        } saved: { _ in
        } undo: { [self] in
            if let index = todos.firstIndex(where: { $0.id == todo.id }) { todos[index].move(to: todo.listId) }
        }
    }

    func addCategory(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let existing = categories.first(where: { $0.name.lowercased() == name.lowercased() }) { return selected = existing.id }
        let id = Todo.newID()
        withAnimation(.snappy(duration: 0.25)) {
            lists.append(.list(id: id, name: name, index: lists.count))
            selected = id
        }
        save(failure: "Couldn't add the category.") {
            try await moneta.todos.addList(name: name, id: id)
        } saved: { _ in
        } undo: { [self] in
            lists.removeAll { $0.id == id }
        }
    }

    func remove(_ category: Category) {
        let before = (lists, todos)
        withAnimation(.snappy(duration: 0.25)) {
            lists.removeAll { $0.id == category.id }
            for index in todos.indices where category.holds(todos[index]) { todos[index].move(to: "inbox") }
        }
        save(failure: "Couldn't remove the category.") {
            try await moneta.todos.dissolveList(category.id)
        } saved: { _ in
        } undo: { [self] in
            (lists, todos) = before
        }
    }

    func clear() {
        session += 1
        last?.cancel()
        last = nil
        saving = 0
        stale = false
        status = .loading
        todos = []
        lists = []
        selected = Category.all.id
        finished = [:]
        carried = nil
        dropped = nil
    }

    private func save<Saved: Sendable>(failure: String, _ call: @escaping @Sendable () async throws -> Saved, saved: @escaping @MainActor (Saved) -> Void,
                                       undo: @escaping @MainActor () -> Void) {
        guard EventStore.fixture == nil else { return }
        saving += 1
        changes += 1
        let started = session
        last = Task { [last] in
            await last?.value
            guard session == started else { return }
            do {
                let result = try await call()
                if session == started { saved(result) }
            } catch {
                Self.log.error("Saving a to-do failed: \(error.localizedDescription)")
                guard session == started else { return }
                eventStore.failure = failure
                withAnimation(.spring(duration: 0.3)) { undo() }
                stale = true
            }
            guard session == started else { return }
            saving -= 1
            if saving == 0, stale { await load() }
        }
    }
}
