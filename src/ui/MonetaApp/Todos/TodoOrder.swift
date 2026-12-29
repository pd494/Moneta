import Moneta
import SwiftUI

extension TodoStore {
    struct Entry: Identifiable {
        let section: String
        var category: Category?
        var todo: Todo?
        var spaced = false

        var id: String { todo?.id ?? "section \(section)" }
    }

    struct Spot: Equatable {
        let section: String
        let after: String?
        let before: String?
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
        let sections = sections(of: moved ?? todos)
        let headed = headed, listed = listed
        return sections.flatMap { section in
            let todos = section.todos.filter { todo in todo.issue.map { listed.contains($0.id) } != true }
            let header = headed ? [Entry(section: section.id, category: section.category)] : []
            let undated = dated ? todos.firstIndex { rank($0) == .distantFuture } : nil
            let shown = headed && isFolded(section.category) ? todos.filter { $0.id == carried?.todo.id } : todos
            return header + shown.enumerated().map { index, todo in
                Entry(section: section.id, todo: todo, spaced: index > 0 && index == undated)
            }
        }
    }

    private var listed: Set<String> {
        guard let provider = category.provider.flatMap(AccountKind.init), case .loaded(let issues) = issueStore.status(of: provider) else { return [] }
        return Set(issues.map(\.id))
    }

    func isListed(_ todo: Todo) -> Bool {
        guard let issue = todo.issue, todos.contains(where: { $0.id == todo.id }) else { return false }
        return listed.contains(issue.id)
    }

    func measured(_ id: String, _ frame: CGRect) {
        if layout.category != category.id { (layout.category, layout.rows) = (category.id, [:]) }
        layout.rows[id] = frame
    }

    func todo(at point: CGPoint) -> Todo? {
        entries.lazy.compactMap(\.todo).first { self.layout.frame(of: $0.id)?.contains(point) == true }
    }

    func spot(at point: CGPoint, for todo: Todo) -> Spot? {
        guard layout.viewport.contains(point), !isListed(todo), todos.contains(where: { $0.id == todo.id }) || !issueStore.isBelowTodos(point) else { return nil }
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
        let hidden = headed && folded.contains(section) ? sections(of: todos).first { $0.id == section }?.todos.filter { $0.id != todo.id } : nil
        let rows = hidden ?? others.filter { $0.section == section }.compactMap(\.todo)
        let row = above?.todo.flatMap { above in rows.firstIndex { $0.id == above.id } }.map { $0 + 1 } ?? 0
        let spot = spot(for: todo, in: section, among: rows, at: row)
        return spot == home(of: todo) ? nil : spot
    }

    func place(_ todo: Todo, at spot: Spot) {
        let before = todos, list = spot.section == section(of: todo) ? nil : spot.section
        let moved = arranged(todo, at: spot)
        guard let index = moved.firstIndex(where: { $0.id == todo.id }) else { return }
        let family = family(of: todo)
        let below = moved[(index + 1)...].first { !family.contains($0.id) }?.id
        todos = moved
        save(failure: "Couldn't move the to-do.") {
            if let list { try await moneta.todos.move(todo.id, to: list) }
            try await moneta.todos.reorder(todo.id, after: below)
        } undo: { [self] in
            restore([todo.id], from: before)
        }
    }

    private func arranged(_ todo: Todo, at spot: Spot) -> [Todo] {
        guard let index = todos.firstIndex(where: { $0.id == todo.id }) else { return todos }
        var moved = todos, placed = moved.remove(at: index)
        if spot.section != section(of: todo) { placed.move(to: spot.section) }
        let after = spot.after.flatMap { id in moved.firstIndex { $0.id == id } }.map { $0 + 1 }
        let before = spot.before.flatMap { id in moved.firstIndex { $0.id == id } }
        moved.insert(placed, at: after ?? before ?? index)
        return moved
    }

    private func spot(for todo: Todo, in section: String, among rows: [Todo], at row: Int) -> Spot {
        let day = rank(todo)
        let after = rows[..<row].last { rank($0) == day }?.id
        return Spot(section: section, after: after, before: after == nil ? rows[row...].first { rank($0) == day }?.id : nil)
    }

    func accepts(_ todo: Todo, in section: String) -> Bool {
        section == self.section(of: todo) || category(of: todo, in: section).id == section
    }

    private func home(of todo: Todo) -> Spot? {
        guard let section = sections.first(where: { $0.todos.contains { $0.id == todo.id } }) else { return nil }
        let rows = section.todos.filter { !isListed($0) }
        guard let row = rows.firstIndex(where: { $0.id == todo.id }) else { return nil }
        return spot(for: todo, in: section.id, among: rows.filter { $0.id != todo.id }, at: row)
    }
}
