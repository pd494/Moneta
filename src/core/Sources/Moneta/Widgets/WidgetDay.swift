import Foundation

public struct WidgetDay: Sendable {
    public let date: Date
    public let knowsEvents: Bool
    public let knowsTodos: Bool
    public let allDay: [WidgetSnapshot.Event]
    public let timed: [WidgetSnapshot.Event]
    public let headline: WidgetSnapshot.Event?
    public let then: WidgetSnapshot.Event?
    public let tomorrow: WidgetSnapshot.Event?
    public let todos: [WidgetSnapshot.Todo]
    public let finishedTodos: Bool

    public var unplannedTodos: [WidgetSnapshot.Todo] {
        let planned = Set(timed.compactMap(\.todo))
        return todos.filter { !planned.contains($0.id) }
    }

    public func agenda(rows: Int) -> [WidgetSnapshot.Event] {
        let days = allDay.prefix(max(1, rows - timed.count))
        return Array((days + timed).prefix(rows))
    }
}

extension WidgetSnapshot {
    private static let headStart: TimeInterval = 600

    public func day(at date: Date, in calendar: Calendar) -> WidgetDay {
        let today = calendar.dateInterval(of: .day, for: date)!
        let ordered = events.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        let allDay = ordered.filter { $0.allDay && $0.start < today.end && $0.end > today.start }
        let horizon = max(today.end, date + Self.headStart + 1)
        let timed = ordered.filter { !$0.allDay && $0.start < horizon && $0.end > date }
        let running = timed.last { $0.start <= date }
        let coming = timed.first { $0.start > date }
        let soon = coming.map { $0.start.timeIntervalSince(date) <= Self.headStart } ?? false
        let headline = soon ? coming : running ?? coming
        let open = todos.filter { ($0.time ?? $0.due ?? date) < today.end }.map { todo in
            var todo = todo
            if let time = todo.time, time < today.start { todo.time = nil }
            return todo
        }
        return WidgetDay(
            date: date,
            knowsEvents: date < eventsEnd,
            knowsTodos: knowsTodos,
            allDay: allDay,
            timed: timed,
            headline: headline ?? allDay.first,
            then: timed.first { $0.start > date && $0 != headline },
            tomorrow: ordered.first { !$0.allDay && calendar.isDate($0.start, inSameDayAs: today.end) },
            todos: open.filter { $0.time != nil }.sorted { $0.time! < $1.time! } + open.filter { $0.time == nil },
            finishedTodos: open.isEmpty && lastDone.map { $0 >= today.start } == true)
    }

    public func changes(from now: Date, in calendar: Calendar) -> [Date] {
        let midnight = calendar.dateInterval(of: .day, for: now)!.end
        let end = calendar.dateInterval(of: .day, for: midnight)!.end
        let edges = events.filter { !$0.allDay }.flatMap { [$0.start - Self.headStart, $0.start, $0.end] }
        return [now] + Set(edges + [midnight, eventsEnd]).filter { $0 > now && $0 < end }.sorted()
    }
}
