import Foundation

public struct TodoPlan: Identifiable, Sendable {
    private static let mostPerDay = 3
    private static let step: TimeInterval = 900

    public let todo: Todo
    public let time: DateInterval

    public var id: String { todo.id }

    public static func fit(_ todos: [Todo], in range: DateInterval, busy: [DateInterval], hours: WorkingHours, zone: TimeZone) -> [TodoPlan] {
        var free = hours.free(in: range, busy: busy, atLeast: Int(step / 60), zone: zone).map(\.times)
        var counts = free.map { _ in 0 }
        return inOrder(todos, before: range.end, today: range.start, zone: zone).compactMap { todo in
            let length = TimeInterval(todo.blockMinutes * 60)
            for day in free.indices where counts[day] < mostPerDay {
                for (index, gap) in free[day].enumerated() {
                    let start = Date(timeIntervalSinceReferenceDate: (gap.start.timeIntervalSinceReferenceDate / step).rounded(.up) * step), end = start + length
                    guard end <= gap.end else { continue }
                    free[day][index] = DateInterval(start: end, end: gap.end)
                    counts[day] += 1
                    return TodoPlan(todo: todo, time: DateInterval(start: start, end: end))
                }
            }
            return nil
        }
        .sorted { $0.time.start < $1.time.start }
    }

    private static func inOrder(_ todos: [Todo], before end: Date, today: Date, zone: TimeZone) -> [Todo] {
        let ranked = todos.enumerated().compactMap { index, todo -> (todo: Todo, rank: (Date, Int, Int))? in
            let due = todo.due?.date(in: zone)
            if let due, due >= end { return nil }
            let urgency = todo.priority.flatMap(Priority.allCases.firstIndex) ?? -1
            return (todo, (due.map { max($0, today) } ?? .distantFuture, -urgency, index))
        }
        return ranked.sorted { $0.rank < $1.rank }.map(\.todo)
    }
}
