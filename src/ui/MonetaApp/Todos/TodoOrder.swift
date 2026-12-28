import Moneta
import SwiftUI

extension TodoStore {
    struct Entry: Identifiable {
        let section: Section
        var todo: Todo?

        var id: String { todo?.id ?? section.rawValue }
    }

    struct Spot: Equatable {
        let section: Section
        let after: String?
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
        var groups = sections
        if let carried, let spot = carried.spot, let target = groups.firstIndex(where: { $0.section == spot.section }) {
            for index in groups.indices { groups[index].todos.removeAll { $0.id == carried.todo.id } }
            let row = spot.after.flatMap { after in groups[target].todos.firstIndex { $0.id == after } }.map { $0 + 1 } ?? 0
            groups[target].todos.insert(carried.todo, at: row)
        }
        return groups.flatMap { group in
            let header = groups.count > 1 || group.section != .undated ? [Entry(section: group.section)] : []
            return header + group.todos.map { Entry(section: group.section, todo: $0) }
        }
    }

    func lead(of entries: [Entry]) -> String? {
        let open = entries.filter { $0.todo.map { !isDone($0) } == true }
        return (open.first { $0.section == .today } ?? open.first { $0.section == .undated } ?? open.first)?.id
    }

    func measured(_ id: String, _ frame: CGRect) {
        if layout.category != category.id { (layout.category, layout.rows) = (category.id, [:]) }
        layout.rows[id] = frame
    }

    func todo(at point: CGPoint) -> Todo? {
        entries.lazy.compactMap(\.todo).first { self.layout.frame(of: $0.id)?.contains(point) == true }
    }

    func spot(at point: CGPoint, for todo: Todo) -> Spot? {
        guard layout.viewport.contains(point) else { return nil }
        let others = entries.filter { $0.todo?.id != todo.id }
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
        let spot = Spot(section: section, after: above?.todo?.id)
        return spot == home(of: todo) ? nil : spot
    }

    func place(_ todo: Todo, at spot: Spot) {
        let before = todos, old = section(of: todo)
        guard let index = todos.firstIndex(where: { $0.id == todo.id }) else { return }
        let first = sections.first { $0.section == spot.section }?.todos.first { $0.id != todo.id }?.id
        var moved = todos, placed = moved.remove(at: index)
        if spot.section != old { placed.due = spot.section == .today ? today(like: todo.due) : nil }
        let due = placed.due
        let slot = spot.after.flatMap { after in moved.firstIndex { $0.id == after } }.map { $0 + 1 } ?? moved.firstIndex { $0.id == first } ?? index
        moved.insert(placed, at: slot)
        let family = family(of: todo)
        let below = moved[(slot + 1)...].first { !family.contains($0.id) }?.id
        todos = moved
        save(failure: "Couldn't move the to-do.") {
            if due != todo.due { try await moneta.todos.edit(todo.id) { $0.due = due } }
            try await moneta.todos.reorder(todo.id, after: below)
        } saved: { _ in
        } undo: { [self] in
            restore([todo.id], from: before)
        }
    }

    private func accepts(_ todo: Todo, in section: Section) -> Bool {
        guard section == .today || section == .undated else { return false }
        if self.section(of: todo) == section { return true }
        let block = eventStore.drawn.blocks[todo.id]
        return section == .today ? block.map(Calendar.current.isDateInToday) ?? true : todo.repeat == nil && block == nil
    }

    private func home(of todo: Todo) -> Spot? {
        guard let group = sections.first(where: { $0.todos.contains { $0.id == todo.id } }),
              let index = group.todos.firstIndex(where: { $0.id == todo.id }) else { return nil }
        return Spot(section: group.section, after: index > 0 ? group.todos[index - 1].id : nil)
    }

    private func today(like due: Due?) -> Due {
        guard let due, due.timed else { return Due(.now, timed: false) }
        let time = Calendar.current.dateComponents([.hour, .minute], from: due.start)
        return Due(Calendar.current.date(bySettingHour: time.hour!, minute: time.minute!, second: 0, of: .now)!, timed: true)
    }
}
