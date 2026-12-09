import Foundation

public struct TodoFilter: Sendable, Hashable {
    public enum Status: Sendable, Hashable { case open, done, all }
    public enum Due: Sendable, Hashable { case today, week, overdue, undated }

    public var list: TodoListID?
    public var due: Due?
    public var status: Status

    public init(list: TodoListID? = nil, due: Due? = nil, status: Status = .open) {
        self.list = list
        self.due = due
        self.status = status
    }

    public static func list(_ list: TodoListID) -> TodoFilter { TodoFilter(list: list) }

    public func matches(_ todo: Todo, now: Date, zone: TimeZone) -> Bool {
        guard list.map({ $0 == todo.list }) ?? true else { return false }
        switch (status, todo.isDone) {
        case (.open, true), (.done, false): return false
        case (.open, false), (.done, true), (.all, _): break
        }
        guard let due else { return true }
        guard let todoDue = todo.due else { return due == .undated }
        let clock = WallClock(zone: zone)
        let today = WallClock.day(of: clock.floating(now))
        let day = switch todoDue {
        case .day(let day): day
        case .at(let instant): WallClock.day(of: clock.floating(instant))
        }
        return switch (due, todoDue) {
        case (.undated, _): false
        case (.today, _): day == today
        case (.week, _): today <= day && day < today.adding(days: 7)
        case (.overdue, .day): day < today
        case (.overdue, .at(let instant)): instant < now
        }
    }
}
