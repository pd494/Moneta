import ArgumentParser
import Foundation
import MonetaCore

extension Moneta {
    func todo(_ reference: String) async throws -> TodoItem {
        let items = await todos(TodoFilter(status: .all)).first { _ in true } ?? []
        return try resolve(reference, among: items, id: \.id.rawValue, name: \.todo.title, noun: "todo")
    }

    func list(_ reference: String?) async throws -> TodoList? {
        guard let reference else { return nil }
        let all = await lists().first { _ in true } ?? []
        return try resolve(reference, among: all, id: \.id.rawValue, name: \.name, noun: "list")
    }

    func listNames() async -> [TodoListID: TodoList] {
        let all = await lists().first { _ in true } ?? []
        return Dictionary(all.map { ($0.id, $0) }) { $1 }
    }
}

private func resolve<Item>(
    _ reference: String, among items: [Item], id: (Item) -> String, name: (Item) -> String, noun: String
) throws -> Item {
    let matches = [
        items.filter { id($0) == reference },
        items.filter { id($0).hasPrefix(reference) },
        items.filter { name($0).caseInsensitiveCompare(reference) == .orderedSame },
    ]
    var ambiguous: [Item] = []
    for found in matches {
        if found.count == 1 { return found[0] }
        if ambiguous.isEmpty { ambiguous = found }
    }
    guard ambiguous.isEmpty else {
        throw ValidationError("\(reference) matches \(ambiguous.count) \(noun)s: \(ambiguous.map(id).joined(separator: ", ")).")
    }
    throw ValidationError("No \(noun) matches \(reference).")
}
