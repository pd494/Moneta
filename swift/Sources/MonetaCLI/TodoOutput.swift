import Foundation
import MonetaCore

extension Output {
    func todos(_ items: [TodoItem], lists: [TodoListID: TodoList]) {
        if json { return emit(items.map { TodoJSON($0, lists: lists) }) }
        print(items.isEmpty ? "No todos." : items.map { line($0, lists: lists) }.joined(separator: "\n"))
    }

    func lists(_ lists: [TodoList]) {
        if json { return emit(lists.map(ListJSON.init)) }
        print(lists.map { "\($0.id)  \($0.name)" }.joined(separator: "\n"))
    }

    func todoReceipt(_ receipt: Receipt, _ verb: String, _ moneta: Moneta, _ target: TodoID? = nil) async {
        let (details, line) = await todoReceiptDetails(receipt, moneta, target)
        if json { return emit(details) }
        print("\(verb)  receipt \(receipt.id)")
        if let line { print(line) }
    }

    func todoReceiptDetails(_ receipt: Receipt, _ moneta: Moneta, _ target: TodoID? = nil) async -> (ReceiptJSON, String?) {
        let created = receipt.created.lazy.compactMap { if case .todo(let id) = $0 { id } else { nil } }.first
        let lists = await moneta.listNames()
        let all = await moneta.todos(TodoFilter(status: .all)).first { _ in true } ?? []
        let item = (target ?? created).flatMap { id in all.first { $0.id == id } }
        let details = ReceiptJSON(
            receipt: receipt.id.description, canUndo: receipt.canUndo, event: nil, todo: item.map { TodoJSON($0, lists: lists) }
        )
        return (details, item.map { line($0, lists: lists) })
    }

    func listReceipt(_ receipt: Receipt, _ verb: String, _ moneta: Moneta) async {
        let all = await moneta.lists().first { _ in true } ?? []
        if json { return emit(ListReceiptJSON(receipt: receipt.id.description, canUndo: receipt.canUndo, lists: all.map(ListJSON.init))) }
        print("\(verb)  receipt \(receipt.id)")
        lists(all)
    }

    func dueText(_ due: TodoDue) -> String {
        switch due {
        case .day(let day): day.description
        case .at(let instant): format(instant, "EEE MMM d HH:mm")
        }
    }

    func todoDetail(_ item: TodoItem, blocks: [Occurrence], lists: [TodoListID: TodoList]) {
        if json { return emit(TodoDetailJSON(todo: TodoJSON(item, lists: lists), blocks: blocks.map(EventJSON.init))) }
        let notes = item.todo.notes.map { "  notes  \($0)" }
        let blockLines = blocks.isEmpty ? ["  no blocks"] : blocks.map { "  block  \(line($0))" }
        print(([line(item, lists: lists), notes].compactMap { $0 } + blockLines).joined(separator: "\n"))
    }

    func line(_ item: TodoItem, lists: [TodoListID: TodoList]) -> String {
        let todo = item.todo
        let due = todo.due.map { "due \(dueText($0))" }
        let estimate = todo.estimate.map { "\($0.components.seconds / 60)m" }
        let list = "[\(lists[todo.list]?.name ?? todo.list.rawValue)]"
        let nextBlock = item.nextBlock.map { "next block \(when($0.time))" }
        return ([todo.id.rawValue, todo.isDone ? "[x]" : "[ ]", todo.title, due, estimate, list, nextBlock, item.sync.rawValue] as [String?])
            .compactMap { $0 }
            .joined(separator: "  ")
    }
}

struct TodoJSON: Encodable {
    let id: String
    let title: String
    let list: String
    let listName: String?
    let notes: String?
    let due: String?
    let estimateMinutes: Int64?
    let completedAt: String?
    let order: String
    let sync: String
    let nextBlock: EventJSON?

    init(_ item: TodoItem, lists: [TodoListID: TodoList]) {
        let todo = item.todo
        id = todo.id.rawValue
        title = todo.title
        list = todo.list.rawValue
        listName = lists[todo.list]?.name
        notes = todo.notes
        due = todo.due.map {
            switch $0 {
            case .day(let day): day.description
            case .at(let instant): instant.ISO8601Format()
            }
        }
        estimateMinutes = todo.estimate.map { $0.components.seconds / 60 }
        completedAt = todo.completedAt?.ISO8601Format()
        order = todo.order.rawValue
        sync = item.sync.rawValue
        nextBlock = item.nextBlock.map(EventJSON.init)
    }
}

private struct TodoDetailJSON: Encodable {
    let todo: TodoJSON
    let blocks: [EventJSON]
}

private struct ListJSON: Encodable {
    let id: String
    let name: String
    let order: String

    init(_ list: TodoList) {
        id = list.id.rawValue
        name = list.name
        order = list.order.rawValue
    }
}

private struct ListReceiptJSON: Encodable {
    let receipt: String
    let canUndo: Bool
    let lists: [ListJSON]
}
