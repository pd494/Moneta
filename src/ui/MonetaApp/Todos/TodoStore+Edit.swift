import Moneta
import SwiftUI

extension TodoStore {
    enum Section: String, CaseIterable {
        case overdue = "Overdue", today = "Today", later = "Later", undated = "No date"
    }

    var sections: [(section: Section, todos: [Todo])] {
        let groups = Dictionary(grouping: top.filter { !isPast($0) }, by: section)
        return Section.allCases.compactMap { section in
            guard let todos = groups[section] else { return nil }
            guard section == .overdue || section == .later else { return (section, todos) }
            return (section, todos.sorted { day($0)! < day($1)! })
        }
    }

    var past: [Todo] { top.filter(isPast).sorted { $0.completedAt! > $1.completedAt! } }

    func steps(of todo: Todo) -> [Todo] { todos.reversed().filter { $0.parentId == todo.id } }

    func section(of todo: Todo) -> Section {
        guard let day = day(todo) else { return .undated }
        if Calendar.current.isDateInToday(day) { return .today }
        return day < .now ? .overdue : .later
    }

    private var top: [Todo] {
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
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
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
        } saved: { _ in
        } undo: { [self] in
            restore(touched, from: before)
        }
    }

    func delete(_ todo: Todo) {
        let before = todos, family = family(of: todo)
        withAnimation(.spring(duration: 0.3)) { todos.removeAll { family.contains($0.id) } }
        save(failure: "Couldn't delete the to-do.") {
            try await moneta.todos.delete(todo.id)
        } saved: { _ in
        } undo: { [self] in
            restore(family, from: before)
        }
    }

    func restore(_ ids: Set<String>, from before: [Todo]) {
        todos.removeAll { ids.contains($0.id) }
        for (index, todo) in before.enumerated() where ids.contains(todo.id) { todos.insert(todo, at: min(index, todos.count)) }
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
