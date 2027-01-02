import Moneta
import SwiftUI

extension TodoStore {
    struct Section: Identifiable {
        let category: Category
        let todos: [Todo]

        var id: String { category.id }
    }

    var sections: [Section] { sections(of: todos) }

    func sections(of todos: [Todo], in shownView: Category? = nil) -> [Section] {
        let view = shownView ?? category
        var groups = Dictionary(grouping: top(of: todos, in: view).filter { !isPast($0) }) { section(of: $0, in: view) }
        let done = past(of: todos), shown = view.id == Category.all.id ? stacked : [view]
        if !done.isEmpty { groups[Category.completed.id] = done }
        return shown.compactMap { category in
            groups[category.id].map { todos in Section(category: category, todos: byDate && view.id == Category.all.id && category.id != Category.completed.id ? byDay(todos) : todos) }
        }
    }

    private func byDay(_ todos: [Todo]) -> [Todo] {
        todos.map { (day: rank($0, byDay: true), todo: $0) }.sorted { $0.day < $1.day }.map(\.todo)
    }

    var past: [Todo] { past(of: todos) }

    private func past(of todos: [Todo]) -> [Todo] {
        top(of: todos, in: .all).filter(isPast).sorted { ($0.completedAt ?? .distantFuture) > ($1.completedAt ?? .distantFuture) }
    }

    var headed: Bool { headed(in: category, with: sections) }

    func headed(in view: Category, with sections: @autoclosure () -> [Section]) -> Bool { view.id == Category.all.id && (lists.count > 1 || !past.isEmpty || sections().count > 1) }

    func steps(of todo: Todo) -> [Todo] { todos.reversed().filter { $0.parentId == todo.id } }

    var dated: Bool { byDate && category.id == Category.all.id }

    func section(of todo: Todo) -> String { section(of: todo, in: category) }

    private func section(of todo: Todo, in view: Category) -> String {
        view.id == Category.all.id ? category(of: todo).id : view.id
    }

    func rank(_ todo: Todo) -> Date { rank(todo, byDay: dated) }

    private func rank(_ todo: Todo, byDay: Bool) -> Date {
        guard byDay, let day = day(todo) else { return .distantFuture }
        return Calendar.current.startOfDay(for: day)
    }

    func isOverdue(_ todo: Todo) -> Bool {
        let today = Calendar.current.startOfDay(for: .now)
        guard !isDone(todo), let day = day(todo), day < today else { return false }
        return eventStore.drawn.blocks[todo.id].map { $0 < today } ?? true
    }

    private func top(of todos: [Todo], in category: Category) -> [Todo] {
        let ids = Set(todos.map(\.id))
        return todos.filter { category.holds($0) && $0.parentId.map(ids.contains) != true }
    }

    func isPast(_ todo: Todo) -> Bool { isDone(todo) && !leaving.contains(todo.id) }

    private func day(_ todo: Todo) -> Date? {
        if let due = todo.due { return due.start }
        guard let block = eventStore.drawn.blocks[todo.id], block >= Calendar.current.startOfDay(for: .now) else { return nil }
        return block
    }

    func add(_ title: String, plain: [String]) {
        let written = Todo(title: title, listId: home(category))
        reading = Task { [reading] in
            let todo = await read(title, plain: plain)?.todo ?? written
            await reading?.value
            guard !Task.isCancelled else { return }
            add(todo)
        }
    }

    @discardableResult func duplicate(_ todo: Todo, titled title: String? = nil, planned: Bool = true) -> Todo {
        var copy = Todo(title: todo.title, listId: todo.listId)
        copy.take(todo, over: copy)
        if let title { copy.title = title }
        add(copy, steps: steps(of: todo).map { TodoForm.Step(title: $0.title) }, planned: planned)
        return copy
    }

    func read(_ text: String, plain: [String], into list: String? = nil) async -> TodoSentence? {
        let list = list ?? home(category)
        let named = lists.map { (id: $0.id, name: $0.name) }
        guard var sentence = try? await TodoSentence(text, plain: plain, lists: named, in: .current), !sentence.phrases.isEmpty else { return nil }
        if let minutes = sentence.todo.estimateMinutes, !(1...1440).contains(minutes) { sentence.todo.estimateMinutes = nil }
        if !sentence.namesList { sentence.todo.move(to: list) }
        return sentence
    }

    func redate(_ id: String, to due: Due?) {
        guard let index = todos.firstIndex(where: { $0.id == id }) else { return }
        let old = todos[index].due
        withAnimation(.change) { todos[index].due = due }
        save(failure: "Couldn't save the to-do.") {
            try await moneta.todos.edit(id) { $0.due = due }
        } undo: { [self] in
            guard let index = todos.firstIndex(where: { $0.id == id }) else { return }
            todos[index].due = old
            eventStore.plan(todos[index])
        }
    }

    func add(_ todo: Todo, steps: [TodoForm.Step], planned: Bool = true, reminders: [Int]? = nil) {
        add(todo, planned: planned, reminders: reminders)
        for step in steps {
            var fresh = Todo(id: step.id, title: step.title, listId: todo.listId)
            fresh.parentId = todo.id
            add(fresh)
        }
    }

    func change(_ old: Todo, to new: Todo, steps: [TodoForm.Step], planned: Bool = true, reminders: [Int]? = nil) {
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
        withAnimation(.change) {
            todos.removeAll { removed.contains($0.id) }
            for index in todos.indices {
                if todos[index].id == old.id { todos[index].take(new, over: old) }
                if todos[index].parentId == old.id { todos[index].listId = new.listId }
                if let step = renamed.first(where: { $0.id == todos[index].id }) { todos[index].title = step.title }
            }
            todos.insert(contentsOf: added.reversed(), at: 0)
        }
        blockChanges.delete(removed)
        if new.title != old.title { blockChanges.rename(old.id, to: new.title) }
        for step in renamed { blockChanges.rename(step.id, to: step.title) }
        let replans = planned && (new.due != old.due || new.due != nil && (new.repeat != old.repeat || reminders != nil))
        if replans, let todo = todo(old.id) { eventStore.plan(todo, reminders: reminders) }
        save(failure: "Couldn't save the to-do.") {
            try await moneta.todos.edit(old.id) { $0.take(new, over: old) }
            for id in removed { try await moneta.todos.delete(id) }
            for step in renamed { try await moneta.todos.edit(step.id) { $0.title = step.title } }
            for step in added { try await moneta.todos.add(step) }
        } undo: { [self] in
            restore(touched, from: before)
            if replans, let todo = todo(old.id) { eventStore.plan(todo) }
        }
    }

    func delete(_ todo: Todo) {
        guard todos.contains(where: { $0.id == todo.id }) else { return }
        let before = todos, family = family(of: todo)
        withAnimation(.change) { todos.removeAll { family.contains($0.id) } }
        blockChanges.delete(family)
        hold(Deletion(todo: todo, family: family, before: before))
    }

    func undoDeletion(_ deletion: Deletion) {
        withAnimation(.change) { restore(deletion.family, from: deletion.before) }
    }

    func send(_ deletion: Deletion) {
        save(failure: "Couldn't delete the to-do.") {
            try await moneta.todos.delete(deletion.todo.id)
        } undo: { [self] in
            undoDeletion(deletion)
        }
    }

    func restore(_ ids: Set<String>, from before: [Todo]) {
        var restored = todos.filter { !ids.contains($0.id) }
        for (index, todo) in before.enumerated() where ids.contains(todo.id) { restored.insert(todo, at: min(index, restored.count)) }
        todos = restored
        blockChanges.restore(ids)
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
