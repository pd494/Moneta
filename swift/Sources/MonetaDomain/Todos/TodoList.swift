public struct TodoList: Sendable, Hashable, Identifiable {
    public let id: TodoListID
    public var name: String
    public var order: OrderKey

    public init(id: TodoListID, name: String, order: OrderKey) {
        self.id = id
        self.name = name
        self.order = order
    }

    public static let inbox = TodoList(id: .inbox, name: "Inbox", order: .middle)
}

extension Identifier where Kind == IdentifierKind.TodoList {
    public static var inbox: TodoListID { TodoListID("inbox")! }
}
