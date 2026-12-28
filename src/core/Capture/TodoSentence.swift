import Foundation

public struct TodoSentence: Sendable {
    public let text: String
    public var todo: Todo
    public let namesList: Bool
    public let phrases: [Range<String.Index>]

    public init(_ text: String, plain: [String], lists: [(id: String, name: String)], in zone: TimeZone) async throws {
        try await self.init(text, plain: plain, lists: lists.map { TodoList(id: $0.id, name: $0.name, orderKey: "") }, in: zone)
    }

    init(_ text: String, plain: [String] = [], lists: [TodoList], in zone: TimeZone, now: Date = .now) async throws {
        var phrases = Phrases(in: text, plain: plain)
        var rest = phrases.readable
        let list = TodoList.take(from: &rest, in: lists)
        phrases.take(leaving: rest)
        let priority = rest.take(/(?:^|\s)!(low|medium|high)(?=\s|$)/.ignoresCase()).flatMap { Priority(rawValue: $0.1.lowercased()) }
        phrases.take(leaving: rest)
        let timing = await Timing(takenFrom: &rest, in: zone, now: now)
        phrases.take(leaving: rest)
        if rest.isEmpty { throw HTTPError(400, "the text needs a title") }
        let due = try timing.repeating?.next(after: timing.due, in: zone, now: now, inclusive: true) ?? timing.due
        var todo = Todo(title: phrases.restored(rest), listId: list?.id ?? Todo.inbox)
        todo.due = due
        todo.estimateMinutes = timing.minutes
        todo.priority = priority
        todo.repeat = timing.repeating
        self.text = text
        self.todo = todo
        namesList = list != nil
        self.phrases = phrases.ranges
    }
}
