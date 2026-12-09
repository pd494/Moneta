import Foundation

public enum AgendaEntry: Sendable, Hashable {
    case event(Occurrence)
    case todo(TodoItem)

    public var blockOf: TodoID? {
        if case .event(let occurrence) = self { occurrence.event.todo?.todo } else { nil }
    }
}

extension Agenda {
    public func entries(in zone: TimeZone) -> [AgendaEntry] {
        let slots = occurrences.map { Slot(entry: .event($0), start: $0.time.interval(in: zone).start, isDayTodo: false, title: $0.event.title, id: $0.id.stableID) }
            + dueTodos.compactMap { item in
                item.todo.due.map { due in
                    Slot(entry: .todo(item), start: due.instant(in: zone), isDayTodo: due.isDay, title: item.todo.title, id: item.id.rawValue)
                }
            }
        return slots.sorted().map(\.entry)
    }
}

private struct Slot: Comparable {
    let entry: AgendaEntry
    let start: Date
    let isDayTodo: Bool
    let title: String
    let id: String

    private var order: (Date, Int, String, String) { (start, isDayTodo ? 0 : 1, title, id) }

    static func < (lhs: Slot, rhs: Slot) -> Bool { lhs.order < rhs.order }
    static func == (lhs: Slot, rhs: Slot) -> Bool { lhs.order == rhs.order }
}

private extension TodoDue {
    var isDay: Bool {
        if case .day = self { true } else { false }
    }
}
