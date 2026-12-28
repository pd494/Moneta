import Foundation

public struct Moneta: Sendable {
    public let backend: Backend
    package let calendars: Calendars
    public let events: Events
    public let contacts: Contacts
    package let findTime: FindTime
    package let agenda: Agenda
    package let liveUpdates: LiveUpdates
    package let insights: TimeInsights
    package let issues: Issues
    package let timeBlocking: TimeBlocking
    public let todos: Todos
    package let capture: SentenceCapture

    public init(
        backend url: URL, sessionFile: String? = ProcessInfo.processInfo.environment["MONETA_SESSION_FILE"], database: LocalDatabase? = nil
    ) {
        backend = Backend(url: url, sessionFile: sessionFile)
        let google = Google(backend: backend)
        calendars = Calendars(google: google)
        events = Events(google: google, calendars: calendars)
        contacts = Contacts(google: google)
        findTime = FindTime(google: google)
        agenda = Agenda(events: events)
        liveUpdates = LiveUpdates(backend: backend, calendars: calendars)
        insights = TimeInsights(calendars: calendars, events: events)
        issues = Issues(backend: backend)
        timeBlocking = TimeBlocking(calendars: calendars, events: events)
        todos = Todos(backend: backend, issues: issues, timeBlocking: timeBlocking, cache: database.map(TodoCache.init))
        capture = SentenceCapture(todos: todos, contacts: contacts)
    }
}
