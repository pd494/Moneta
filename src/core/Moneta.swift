import Foundation

public struct Moneta: Sendable {
    public let backend: Backend
    public let calendars: Calendars
    public let events: Events
    public let contacts: Contacts
    public let findTime: FindTime
    package let agenda: Agenda
    package let liveUpdates: LiveUpdates
    package let insights: TimeInsights
    public let issues: Issues
    package let timeBlocking: TimeBlocking
    public let todos: Todos
    package let capture: SentenceCapture

    public init(
        backend url: URL, sessionFile: String? = ProcessInfo.processInfo.environment["MONETA_SESSION_FILE"], database: LocalDatabase? = nil,
        locksTodos: Bool = false
    ) {
        backend = Backend(url: url, sessionFile: sessionFile, database: database)
        let service = AccountCalendars(backend: backend)
        calendars = Calendars(service: service)
        events = Events(service: service, calendars: calendars)
        contacts = Contacts(google: Google(backend: backend))
        findTime = FindTime(service: service)
        agenda = Agenda(events: events)
        liveUpdates = LiveUpdates(backend: backend, calendars: calendars)
        insights = TimeInsights(calendars: calendars, events: events)
        issues = Issues(backend: backend)
        timeBlocking = TimeBlocking(events: events)
        todos = Todos(backend: backend, issues: issues, timeBlocking: timeBlocking, cache: database.map(TodoCache.init), lock: TodoLock(backend: backend, makesKey: locksTodos))
        capture = SentenceCapture(todos: todos, contacts: contacts)
    }
}
