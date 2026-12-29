import Foundation

public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public struct Event: Codable, Hashable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let start, end: Date
        public let allDay: Bool
        public let color: String?
        public let calendar: String?
        public let todo: String?

        public init(id: String, title: String, start: Date, end: Date, allDay: Bool = false, color: String? = nil, calendar: String? = nil, todo: String? = nil) {
            self.id = id
            self.title = title
            self.start = start
            self.end = end
            self.allDay = allDay
            self.color = color
            self.calendar = calendar
            self.todo = todo
        }
    }

    public struct Todo: Codable, Hashable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let category: String?
        public let color: String?
        public internal(set) var time: Date?
        public let due: Date?

        public init(id: String, title: String, category: String? = nil, color: String? = nil, time: Date? = nil, due: Date? = nil) {
            self.id = id
            self.title = title
            self.category = category
            self.color = color
            self.time = time
            self.due = due
        }
    }

    public var events: [Event]
    public var eventsEnd: Date
    public var todos: [Todo]
    public var knowsTodos: Bool
    public var lastDone: Date?
    public var zone: String?

    public init(events: [Event] = [], eventsEnd: Date = .distantPast, todos: [Todo] = [], knowsTodos: Bool = true, lastDone: Date? = nil) {
        self.events = events
        self.eventsEnd = eventsEnd
        self.todos = todos
        self.knowsTodos = knowsTodos
        self.lastDone = lastDone
    }
}

extension WidgetSnapshot {
    public static let group = "group.dev.pd494.moneta"

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    private static var file: URL? { folder?.appending(path: "widgets.json") }

    public static func saved() -> WidgetSnapshot? {
        file.flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: Data(contentsOf: $0)) }
    }

    public func save() throws {
        guard let file = Self.file else { throw CocoaError(.fileNoSuchFile) }
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    public static func clear() {
        if let file { try? FileManager.default.removeItem(at: file) }
    }
}
