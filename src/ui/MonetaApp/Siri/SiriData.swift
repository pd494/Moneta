import Foundation
import Moneta

enum SiriError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut, noCalendar, unsaved, noCall, gone, goneEvent, readOnly, wrongScope, guests, noPlaces

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Open Moneta and sign in first."
        case .noCalendar: "There's no calendar to add events to. Open Moneta to connect one."
        case .unsaved: "Moneta couldn't save that. Try again in the app."
        case .noCall: "You have no calls left today."
        case .gone: "That to-do isn't in Moneta anymore."
        case .goneEvent: "That event isn't in Moneta anymore."
        case .readOnly: "That event is on a calendar you can't change."
        case .wrongScope: "That change doesn't work for only this part of a repeating event. Change it in Moneta."
        case .guests: "This involves guests, so make the change in Moneta. You can choose there who gets an email."
        case .noPlaces: "Moneta can't remind you at a place yet."
        }
    }
}

@MainActor enum SiriData {
    private static let freshening = Duration.seconds(3)
    static let sending = Duration.seconds(5)

    static func read() async throws {
        if EventStore.fixture == nil, await moneta.backend.signedOut { throw SiriError.signedOut }
        await eventStore.readSaved()
        await todoStore.readSaved()
        _ = await eventStore.finishDrawing()
    }

    static func sendEvents() async throws {
        eventStore.failure = nil
        await eventStore.finishSending(within: sending)
        if eventStore.failure != nil { throw SiriError.unsaved }
    }

    static func freshen() async throws {
        try await read()
        guard EventStore.fixture == nil else { return }
        await work(atMost: freshening) {
            async let events = eventStore.refreshInBackground()
            async let todos: Void = todoStore.load()
            _ = await (events, todos)
        }
        _ = await eventStore.finishDrawing()
    }

    static func events(from start: Date, to end: Date) -> [CalendarEvent] {
        eventStore.rows(in: DateInterval(start: start, end: end)).filter { !$0.declined && !$0.done && $0.end > start }.inDayOrder
    }

    static var indexed: [CalendarEvent] {
        eventStore.rows(in: DateInterval(start: .now - 30 * 86400, duration: 120 * 86400)).filter { !$0.declined && !$0.fromHealth }
    }

    static func event(_ id: String) -> Event? {
        EventSpot(text: id).flatMap { eventStore.loaded.event($0, zone: eventStore.drawn.zone) }
    }

    static func times(_ start: Date, _ end: Date?, allDay: Bool) -> (start: Date, end: Date) {
        guard allDay else { return (start, end.map { max($0, start) } ?? start + preferences.eventLength) }
        let calendar = Calendar.current(in: eventStore.drawn.zone)
        let first = calendar.startOfDay(for: start), next = calendar.date(byAdding: .day, value: 1, to: first)!
        return (first, end.map { max(calendar.startOfDay(for: $0), next) } ?? next)
    }

    static func checkOff(_ id: String) async throws {
        let due = todoStore.todos.first { $0.id == id }?.due
        let finished = await todoStore.finish(id)
        let moved = todoStore.todos.first { $0.id == id }.map { $0.due != due } ?? true
        guard finished || moved else { throw SiriError.unsaved }
        widgetFeed.finish(id)
    }

    static var openTodos: [Todo] {
        let ids = Set(todoStore.todos.map(\.id))
        return todoStore.todos.filter { !todoStore.isDone($0) && $0.parentId.map(ids.contains) != true }
    }
}

@MainActor func work(atMost limit: Duration, on job: @escaping @MainActor () async -> Void) async {
    let (working, end) = AsyncStream.makeStream(of: Void.self)
    Task {
        await job()
        end.finish()
    }
    Task {
        try? await Task.sleep(for: limit)
        end.finish()
    }
    for await _ in working {}
}
