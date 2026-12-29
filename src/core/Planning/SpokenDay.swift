import Foundation

public struct SpokenDay: Sendable {
    private static let most = 5

    private let day: String
    private let events: [String]
    private let todos: [String]

    public init(_ day: String, events: [(title: String, time: String?)], todos: [String]) {
        self.day = day
        self.events = events.map { event in event.time.map { "\(event.title) at \($0)" } ?? "\(event.title), all day" }
        self.todos = todos
    }

    public var text: String {
        let events = Self.count(events, of: "event").map { "You have \($0.count) \(day): \($0.names)." }
        let todos = Self.count(todos, of: "to-do").map { events == nil ? "You have \($0.count) \(day): \($0.names)." : "You also have \($0.count): \($0.names)." }
        let parts = [events, todos].compactMap(\.self)
        return parts.isEmpty ? "You have nothing planned \(day)." : parts.joined(separator: " ")
    }

    private static func count(_ names: [String], of kind: String) -> (count: String, names: String)? {
        guard !names.isEmpty else { return nil }
        let shown = names.count > most + 1 ? names.prefix(most) + ["\(names.count - most) more"] : names[...]
        let joined = shown.contains { $0.contains(",") } ? shown.joined(separator: "; ") : shown.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        return (names.count == 1 ? "1 \(kind)" : "\(names.count) \(kind)s", joined)
    }
}
