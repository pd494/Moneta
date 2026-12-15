import Foundation

package struct Moneta: Sendable {
    package let backend: Backend
    package let calendars: Calendars
    package let events: Events
    package let contacts: Contacts
    package let findTime: FindTime
    package let agenda: Agenda
    package let liveUpdates: LiveUpdates
    package let insights: TimeInsights
    package let issues: Issues
    package let timeBlocking: TimeBlocking
    package let todos: Todos
    package let capture: SentenceCapture

    package init(backend url: URL, sessionFile: String? = ProcessInfo.processInfo.environment["MONETA_SESSION_FILE"]) {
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
        todos = Todos(backend: backend, issues: issues, timeBlocking: timeBlocking)
        capture = SentenceCapture(todos: todos, contacts: contacts)
    }
}
