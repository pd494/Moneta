import Foundation

public struct Todo: Sendable, Hashable, Identifiable {
    public let id: TodoID
    public var list: TodoListID
    public var order: OrderKey
    public var title: String
    public var notes: String?
    public var due: TodoDue?
    public var estimate: Duration?
    public var completedAt: Date?
    public var `repeat`: TodoRepeat?
    public var source: IssueLink?

    public init(
        id: TodoID, list: TodoListID, order: OrderKey, title: String, notes: String? = nil, due: TodoDue? = nil,
        estimate: Duration? = nil, completedAt: Date? = nil, repeat: TodoRepeat? = nil, source: IssueLink? = nil
    ) {
        self.id = id
        self.list = list
        self.order = order
        self.title = title
        self.notes = notes
        self.due = due
        self.estimate = estimate
        self.completedAt = completedAt
        self.repeat = `repeat`
        self.source = source
    }

    public var isDone: Bool { completedAt != nil }
}

public struct TodoItem: Sendable, Hashable, Identifiable {
    public let todo: Todo
    public let sync: SyncMark
    public let nextBlock: Occurrence?

    public init(todo: Todo, sync: SyncMark, nextBlock: Occurrence? = nil) {
        self.todo = todo
        self.sync = sync
        self.nextBlock = nextBlock
    }

    public func withNextBlock(_ block: Occurrence?) -> TodoItem {
        TodoItem(todo: todo, sync: sync, nextBlock: block)
    }

    public var id: TodoID { todo.id }
    public var isDone: Bool { todo.isDone }
}
