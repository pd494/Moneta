import Moneta
import SwiftUI
import os

@MainActor let todoStore = TodoStore()

@MainActor @Observable final class TodoStore {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "todos")

    struct Carried {
        let todo: Todo
        var point: CGPoint
        var start: Date?
    }

    private(set) var todos: [Todo] = []
    var carried: Carried?
    private var finished: [String: Bool] = [:]
    @ObservationIgnored private var saving = 0
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var last: Task<Void, Never>?

    var open: Int { todos.count { !isDone($0) } }

    func isDone(_ todo: Todo) -> Bool { finished[todo.id] ?? (todo.completedAt != nil) }

    func load() async {
        guard EventStore.fixture == nil else {
            #if DEBUG
            if todos.isEmpty { todos = Self.fixture }
            #endif
            return
        }
        guard saving == 0 else { return }
        let started = session
        do {
            let loaded = try await moneta.todos.all()
            guard session == started, saving == 0 else { return }
            let today = Calendar.current.startOfDay(for: .now)
            todos = loaded.filter { $0.completedAt.map { $0 >= today } ?? true }.reversed()
            finished = [:]
        } catch {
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
        } undo: { [self] in
            todos.removeAll { $0.id == todo.id }
        }
    }

    func toggle(_ todo: Todo) {
        let done = !isDone(todo)
        finished[todo.id] = done
        save(failure: "Couldn't save the to-do.") {
            if done {
                try await moneta.todos.complete(todo.id, in: .current)
            } else {
                try await moneta.todos.reopen(todo.id)
            }
        } undo: { [self] in
            finished[todo.id] = !done
        }
    }

    func clear() {
        session += 1
        todos = []
        finished = [:]
        carried = nil
    }

    private func save(failure: String, _ call: @escaping @Sendable () async throws -> Void, undo: @escaping @MainActor () -> Void) {
        guard EventStore.fixture == nil else { return }
        saving += 1
        let started = session
        last = Task { [last] in
            await last?.value
            defer { saving -= 1 }
            guard session == started else { return }
            do {
                try await call()
            } catch {
                Self.log.error("Saving a to-do failed: \(error.localizedDescription)")
                guard session == started else { return }
                eventStore.failure = failure
                withAnimation(.spring(duration: 0.3)) { undo() }
            }
        }
    }

    #if DEBUG
    private static let fixture = ["Reply to landlord", "Fix event card shadow", "Book flights to Austin", "Review the drag code",
                                  "Call mom", "Polish month view", "Buy groceries", "Renew passport"].map { Todo(title: $0) }
    #endif
}
