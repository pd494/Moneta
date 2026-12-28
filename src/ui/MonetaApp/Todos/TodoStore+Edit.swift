import Moneta
import SwiftUI

extension TodoStore {
    static let loose = "inbox"

    struct Section: Identifiable {
        let id: String
        let category: Category?
        let todos: [Todo]
    }

    var sections: [Section] { sections(of: todos) }

    func sections(of todos: [Todo]) -> [Section] {
        let groups = Dictionary(grouping: top(of: todos).filter { !isPast($0) }, by: section)
        let order = category.id == Category.all.id ? categories.dropFirst().map(\.id) + [Self.loose] : [category.id]
        return order.compactMap { id in
            groups[id].map { todos in Section(id: id, category: categories.first { $0.id == id }, todos: dated ? todos.sorted { rank($0) < rank($1) } : todos) }
        }
    }

    var past: [Todo] { top(of: todos).filter(isPast).sorted { $0.completedAt! > $1.completedAt! } }

    func steps(of todo: Todo) -> [Todo] { todos.reversed().filter { $0.parentId == todo.id } }

    var dated: Bool { byDate || category.id != Category.all.id }

    func section(of todo: Todo) -> String {
        category.id == Category.all.id ? category(of: todo)?.id ?? Self.loose : category.id
    }

    func rank(_ todo: Todo) -> Date {
        guard dated, let day = day(todo) else { return .distantFuture }
        return Calendar.current.startOfDay(for: day)
    }

    func isOverdue(_ todo: Todo) -> Bool {
        let today = Calendar.current.startOfDay(for: .now)
        guard !isDone(todo), let day = day(todo), day < today else { return false }
        return eventStore.drawn.blocks[todo.id].map { $0 < today } ?? true
    }

    private func top(of todos: [Todo]) -> [Todo] {
        let ids = Set(todos.map(\.id)), category = category
        return todos.filter { category.holds($0) && $0.parentId.map(ids.contains) != true }
    }

    private func isPast(_ todo: Todo) -> Bool {
        guard isDone(todo), let completed = todo.completedAt else { return false }
        return completed < Calendar.current.startOfDay(for: .now)
    }

    private func day(_ todo: Todo) -> Date? {
        if let due = todo.due { return due.start }
        guard let block = eventStore.drawn.blocks[todo.id], block >= Calendar.current.startOfDay(for: .now) else { return nil }
        return block
    }

    func add(_ title: String, plain: Bool) {
        let written = Todo(title: title, listId: home(category))
        reading = Task { [reading] in
            let todo = plain ? written : await read(title) ?? written
            await reading?.value
            if !Task.isCancelled { add(todo) }
        }
    }

    func read(_ text: String) async -> Todo? {
        let list = home(category)
        let named = lists.map { (id: $0.id, name: $0.name) }
        guard var todo = try? await Todo(parsing: text, lists: named, in: .current) else { return nil }
        if let minutes = todo.estimateMinutes, !(1...1440).contains(minutes) { todo.estimateMinutes = nil }
        let said = todo.due != nil || todo.estimateMinutes != nil || todo.priority != nil || todo.repeat != nil || todo.listId != "inbox"
        guard said else { return nil }
        if todo.listId == "inbox" { todo.move(to: list) }
        return todo
    }

    func change(_ old: Todo, to new: Todo, steps: [TodoForm.Step]) {
        let before = todos, current = self.steps(of: old)
        let touched = Set([old.id] + current.map(\.id) + steps.map(\.id))
        let kept = Set(steps.map(\.id)), known = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0.title) })
        let removed = current.map(\.id).filter { !kept.contains($0) }
        let renamed = steps.filter { known[$0.id] != nil && known[$0.id] != $0.title }
        let added = steps.filter { known[$0.id] == nil }.map { step in
            var todo = Todo(id: step.id, title: step.title, listId: new.listId)
            todo.parentId = old.id
            return todo
        }
        withAnimation(.spring(duration: 0.3)) {
            todos.removeAll { removed.contains($0.id) }
            for index in todos.indices {
                if todos[index].id == old.id { todos[index].take(new, over: old) }
                if todos[index].parentId == old.id { todos[index].listId = new.listId }
                if let step = renamed.first(where: { $0.id == todos[index].id }) { todos[index].title = step.title }
            }
            todos.insert(contentsOf: added.reversed(), at: 0)
        }
        save(failure: "Couldn't save the to-do.") {
            try await moneta.todos.edit(old.id) { $0.take(new, over: old) }
            for id in removed { try await moneta.todos.delete(id) }
            for step in renamed { try await moneta.todos.edit(step.id) { $0.title = step.title } }
            for step in added { try await moneta.todos.add(step) }
        } undo: { [self] in
            restore(touched, from: before)
        }
    }

    func delete(_ todo: Todo) {
        let before = todos, family = family(of: todo)
        withAnimation(.spring(duration: 0.3)) { todos.removeAll { family.contains($0.id) } }
        save(failure: "Couldn't delete the to-do.") {
            try await moneta.todos.delete(todo.id)
        } undo: { [self] in
            restore(family, from: before)
        }
    }

    func restore(_ ids: Set<String>, from before: [Todo]) {
        var restored = todos.filter { !ids.contains($0.id) }
        for (index, todo) in before.enumerated() where ids.contains(todo.id) { restored.insert(todo, at: min(index, restored.count)) }
        todos = restored
    }

    func family(of todo: Todo) -> Set<String> {
        var family: Set = [todo.id], grew = true
        while grew {
            let more = todos.filter { $0.parentId.map(family.contains) == true }.map(\.id)
            grew = !family.isSuperset(of: more)
            family.formUnion(more)
        }
        return family
    }
}
