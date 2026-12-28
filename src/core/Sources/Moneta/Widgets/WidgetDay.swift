import Foundation

public struct WidgetDay: Sendable {
    public enum Status: Equatable, Sendable {
        case free(until: Date?)
        case busy(until: Date)
    }

    public static let reach: TimeInterval = 12 * 3600

    public let date: Date
    public let knowsEvents: Bool
    public let knowsTodos: Bool
    public let status: Status
    public let allDay: [WidgetSnapshot.Event]
    public let timed: [WidgetSnapshot.Event]
    public let ahead: [WidgetSnapshot.Event]
    public let tomorrow: WidgetSnapshot.Event?
    public let todos: [WidgetSnapshot.Todo]
    public let late: Set<String>
    public let finishedTodos: Bool

    public var agenda: [WidgetSnapshot.Event] { timed + allDay }
    public var subject: WidgetSnapshot.Event? { timed.last { $0.start <= date } ?? agenda.first }

    public var unplannedTodos: [WidgetSnapshot.Todo] {
        let planned = Set(timed.compactMap(\.todo))
        return todos.filter { !planned.contains($0.id) }
    }
}

extension WidgetSnapshot {
    private static let notice: TimeInterval = 3600

    public func day(at date: Date, in calendar: Calendar) -> WidgetDay {
        let today = calendar.dateInterval(of: .day, for: date)!
        let ordered = events.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        let left = ordered.filter { !$0.allDay && $0.end > date }
        let horizon = max(today.end, date + Self.notice + 1)
        let timed = left.filter { $0.start < horizon }
        let late = Set(todos.filter { ($0.due ?? $0.time).map { $0 < today.start } == true }.map(\.id))
        let open = todos.filter { ($0.time ?? $0.due ?? date) < today.end }.map { todo in
            var todo = todo
            if let time = todo.time, time < today.start { todo.time = nil }
            return todo
        }
        let planned = open.filter { $0.time != nil }.sorted { $0.time! < $1.time! }
        let unplanned = open.filter { $0.time == nil }
        return WidgetDay(
            date: date,
            knowsEvents: date < eventsEnd,
            knowsTodos: knowsTodos,
            status: Self.status(at: date, timed),
            allDay: ordered.filter { $0.allDay && $0.start < today.end && $0.end > today.start },
            timed: timed,
            ahead: left.filter { $0.start < date + WidgetDay.reach },
            tomorrow: ordered.first { !$0.allDay && calendar.isDate($0.start, inSameDayAs: today.end) },
            todos: planned + unplanned.filter { !late.contains($0.id) } + unplanned.filter { late.contains($0.id) },
            late: late.subtracting(planned.map(\.id)),
            finishedTodos: open.isEmpty && lastDone.map { $0 >= today.start } == true)
    }

    private static func status(at date: Date, _ timed: [Event]) -> WidgetDay.Status {
        guard let first = timed.first, first.start <= date else { return .free(until: timed.first?.start) }
        return .busy(until: timed.reduce(first.end) { end, next in next.start <= end ? max(end, next.end) : end })
    }

    public func changes(from now: Date, in calendar: Calendar) -> [Date] {
        let midnight = calendar.dateInterval(of: .day, for: now)!.end
        let end = calendar.dateInterval(of: .day, for: midnight)!.end
        let edges = events.filter { !$0.allDay }.flatMap { [$0.start - Self.notice, $0.start, $0.end] }
        return [now] + Set(edges + [midnight, eventsEnd]).filter { $0 > now && $0 < end }.sorted()
    }
}
