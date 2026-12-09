import Foundation

public struct TodoDraft: Sendable, Hashable {
    public var list: TodoListID?
    public var title: String
    public var notes: String?
    public var due: TodoDue?
    public var estimate: Duration?
    public var `repeat`: TodoRepeat?

    public init(title: String) { self.title = title }
}

public enum TodoDue: Sendable, Hashable, Codable {
    case day(CivilDate)
    case at(Date)
}

public enum TodoRepeat: Sendable, Hashable, Codable {
    case schedule(Calendar.RecurrenceRule)
    case afterCompletion(days: Int)
}

public struct TodoLink: Sendable, Hashable, Codable {
    public let todo: TodoID
    public let occurrence: CivilDate?

    public init(todo: TodoID, occurrence: CivilDate? = nil) {
        self.todo = todo
        self.occurrence = occurrence
    }
}
