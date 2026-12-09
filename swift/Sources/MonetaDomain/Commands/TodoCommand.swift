import Foundation

public enum TodoCommand: Sendable {
    case create(TodoDraft)
    case edit(TodoID, @Sendable (inout Todo) -> Void)
    case complete(TodoID)
    case reopen(TodoID)
    case delete(TodoID)
    case move(TodoID, TodoPlacement)
    case timeBlock(TodoID, calendar: CalendarID, start: Date, length: Duration?)
}

public enum TodoPlacement: Sendable, Hashable {
    case top(of: TodoListID)
    case bottom(of: TodoListID)
    case before(TodoID)
    case after(TodoID)
}

public enum TodoListCommand: Sendable {
    case create(name: String)
    case rename(TodoListID, to: String)
    case delete(TodoListID)
    case move(TodoListID, ListPlacement)
}

public enum ListPlacement: Sendable, Hashable {
    case first
    case last
    case before(TodoListID)
    case after(TodoListID)
}
