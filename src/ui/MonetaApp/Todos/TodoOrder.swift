import Moneta
import SwiftUI

extension TodoStore {
    struct Entry: Identifiable {
        let section: String
        var category: Category?
        var todo: Todo?

        var finished: Bool { section == Category.completed.id }
        var id: String { todo?.id ?? "section \(section)" }
    }

    struct Spot: Equatable {
        let section: String
        let after: String?
        let before: String?
        let day: Date
    }

    struct Aim {
        let drag: UUID
        let revision: Int
        let category: String
        let folded: Set<String>
        let sections: [Section]
        let headed: Bool
        let home: Spot?
        var spot: Spot?
        var others: [Entry]
    }

    struct Layout {
        nonisolated static let space = "todos"

        var category = ""
        var rows: [String: CGRect] = [:]
        var content = CGRect.zero
        var viewport = CGRect.zero

        func frame(of id: String) -> CGRect? { rows[id]?.offsetBy(dx: content.minX, dy: content.minY) }
    }

    var entries: [Entry] {
        if sliding != nil { return slid.map { Entry(section: $0.id, category: $0) } }
        let moved = carried.flatMap { carried in carried.spot.map { arranged(carried.todo, at: $0) } }
        return entries(of: moved ?? todos, in: category)
    }

    func entries(of todos: [Todo], in view: Category) -> [Entry] {
        let sections = sections(of: todos, in: view)
        let headed = headed(in: view, with: sections)
        return sections.flatMap { section in
            let todos = section.todos
            let header = headed ? [Entry(section: section.id, category: section.category)] : []
            let shown = headed && isFolded(section.category) ? todos.filter { $0.id == carried?.todo.id } : todos
            return header + shown.map { Entry(section: section.id, todo: $0) }
        }
    }

    func measured(_ id: String, _ frame: CGRect) {
        if layout.category != category.id { (layout.category, layout.rows) = (category.id, [:]) }
        layout.rows[id] = frame
    }

    func todo(at point: CGPoint) -> Todo? {
        entries.lazy.filter { !$0.finished }.compactMap(\.todo).first { self.layout.frame(of: $0.id)?.contains(point) == true }
    }

    func todo(rowAt point: CGPoint) -> Todo? {
        entries.lazy.compactMap(\.todo).first { self.layout.frame(of: $0.id)?.contains(point) == true }
    }

    func spot(at point: CGPoint, for carried: Carried) -> Spot? {
        guard layout.viewport.contains(point) else { return nil }
        let todo = carried.todo, aim = aiming(for: carried), others = aim.others
        var above: Entry?, measured = false
        for entry in others {
            if let frame = layout.frame(of: entry.id) {
                if frame.midY > point.y { break }
                measured = true
            } else if measured {
                break
            }
            above = entry
        }
        guard let section = above?.section ?? others.first?.section, accepts(todo, in: section) else { return nil }
        let hidden = aim.headed && folded.contains(section) ? aim.sections.first { $0.id == section }?.todos.filter { $0.id != todo.id } : nil
        let rows = hidden ?? others.filter { $0.section == section }.compactMap(\.todo)
        let row = above?.todo.flatMap { above in rows.firstIndex { $0.id == above.id } }.map { $0 + 1 } ?? 0
        let spot = spot(for: todo, in: section, among: rows, at: row)
        return spot == aim.home ? nil : spot
    }

    private func aiming(for carried: Carried) -> Aim {
        if var aim = aimed, aim.drag == carried.id, aim.revision == revision, aim.category == category.id, aim.folded == folded {
            if aim.spot != carried.spot {
                (aim.spot, aim.others) = (carried.spot, others(than: carried.todo))
                aimed = aim
            }
            return aim
        }
        let current = sections
        let aim = Aim(drag: carried.id, revision: revision, category: category.id, folded: folded, sections: current, headed: headed(in: category, with: current),
                      home: home(of: carried.todo, in: current), spot: carried.spot, others: others(than: carried.todo))
        aimed = aim
        return aim
    }

    private func others(than todo: Todo) -> [Entry] { entries.filter { !$0.finished && $0.todo?.id != todo.id } }

    func place(_ todo: Todo, at spot: Spot) {
        let before = todos
        keep(arranged(todo, at: spot), moving: todo.id)
        let due = todos.first { $0.id == todo.id }?.due
        guard due != todo.due else { return }
        offerUndo(of: todo, due.map { "Moved to \(Due.name($0.start))" } ?? "Date removed", from: before)
    }

    func keep(_ arranged: [Todo], moving id: String) {
        let before = todos
        guard let old = before.first(where: { $0.id == id }), let index = arranged.firstIndex(where: { $0.id == id }) else { return }
        let new = arranged[index], family = family(of: old)
        let below = arranged[(index + 1)...].first { !family.contains($0.id) }?.id
        todos = arranged
        if new.due != old.due { eventStore.plan(new) }
        save(failure: "Couldn't move the to-do.") {
            if new.listId != old.listId { try await moneta.todos.move(id, to: new.listId) }
            if new.due != old.due { try await moneta.todos.edit(id) { $0.due = new.due } }
            try await moneta.todos.reorder(id, after: below)
        } undo: { [self] in
            restore([id], from: before)
            if new.due != old.due { eventStore.plan(old) }
        }
    }

    private func arranged(_ todo: Todo, at spot: Spot) -> [Todo] {
        guard let index = todos.firstIndex(where: { $0.id == todo.id }) else { return todos }
        var moved = todos, placed = moved.remove(at: index)
        if spot.section != section(of: todo) { placed.move(to: spot.section) }
        if spot.day != rank(todo) { placed.due = spot.day == .distantFuture ? nil : Due(spot.day, timeOf: todo.due) }
        let after = spot.after.flatMap { id in moved.firstIndex { $0.id == id } }.map { $0 + 1 }
        let before = spot.before.flatMap { id in moved.firstIndex { $0.id == id } }
        moved.insert(placed, at: after ?? before ?? index)
        return moved
    }

    private func spot(for todo: Todo, in section: String, among rows: [Todo], at row: Int) -> Spot {
        let day = day(for: todo, among: rows, at: row)
        let after = rows[..<row].last { rank($0) == day }?.id
        return Spot(section: section, after: after, before: after == nil ? rows[row...].first { rank($0) == day }?.id : nil, day: day)
    }

    private func day(for todo: Todo, among rows: [Todo], at row: Int) -> Date {
        let own = rank(todo)
        guard dated, todo.repeat == nil, todo.due != nil || eventStore.drawn.blocks[todo.id] == nil else { return own }
        let near = [row - 1, row].filter(rows.indices.contains).map { rank(rows[$0]) }
        return near.contains(own) ? own : near.first ?? own
    }

    func accepts(_ todo: Todo, in section: String) -> Bool {
        section == self.section(of: todo) || category(of: todo, in: section).id == section
    }

    private func home(of todo: Todo, in sections: [Section]) -> Spot? {
        guard let section = sections.first(where: { $0.todos.contains { $0.id == todo.id } }) else { return nil }
        let rows = section.todos
        guard let row = rows.firstIndex(where: { $0.id == todo.id }) else { return nil }
        return spot(for: todo, in: section.id, among: rows.filter { $0.id != todo.id }, at: row)
    }
}
