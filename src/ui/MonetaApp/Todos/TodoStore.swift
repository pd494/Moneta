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
        var start: Date?
    }

    enum Status {
        case loading, loaded, failed
    }

    private(set) var todos: [Todo] = []
    var carried: Carried? { didSet { if carried == nil { finger = nil } } }
    var finger: CGPoint?
    private var finished: [String: Bool] = [:]
    private(set) var status = Status.loading
    @ObservationIgnored private var saving = 0
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var stale = false
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var last: Task<Void, Never>?

    var open: Int { todos.count { !isDone($0) } }

    func isDone(_ todo: Todo) -> Bool { finished[todo.id] ?? (todo.completedAt != nil) }

    func load() async {
        guard EventStore.fixture == nil else {
            #if DEBUG
            if status == .loading { (todos, finished) = Self.fixture }
            #endif
            status = .loaded
            return
        }
        guard saving == 0 else { return stale = true }
        if status == .failed { status = .loading }
        stale = false
        let started = session, before = changes
        do {
            let loaded = try await moneta.todos.all()
            guard session == started else { return }
            guard changes == before else { return await load() }
            let today = Calendar.current.startOfDay(for: .now)
            todos = loaded.filter { $0.completedAt.map { $0 >= today } ?? true }.reversed()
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
        let todo = Todo(title: title)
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

    func clear() {
        session += 1
        last?.cancel()
        last = nil
        saving = 0
        stale = false
        status = .loading
        todos = []
        finished = [:]
        carried = nil
    }

    private func save(failure: String, _ call: @escaping @Sendable () async throws -> Todo, saved: @escaping @MainActor (Todo) -> Void,
                      undo: @escaping @MainActor () -> Void) {
        guard EventStore.fixture == nil else { return }
        saving += 1
        changes += 1
        let started = session
        last = Task { [last] in
            await last?.value
            guard session == started else { return }
            do {
                let todo = try await call()
                if session == started { saved(todo) }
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

    #if DEBUG
    private static var fixture: ([Todo], [String: Bool]) {
        let todos = fixtureTodos(UserDefaults.standard.string(forKey: "todoData") ?? "")
        return (todos.map(\.todo), Dictionary(uniqueKeysWithValues: todos.filter(\.done).map { ($0.todo.id, true) }))
    }
    #endif
}
