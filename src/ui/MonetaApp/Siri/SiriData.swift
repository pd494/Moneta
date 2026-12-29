import Foundation
import Moneta

enum SiriError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut, noCalendar, unsaved, unloaded, noCall, gone, goneEvent, readOnly, wrongScope, guests, noPlaces, noRepeat

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Open Moneta and sign in first."
        case .noCalendar: "There's no calendar to add events to. Open Moneta to connect one."
        case .unsaved: "Moneta couldn't save that. Try again in the app."
        case .unloaded: "Moneta couldn't load your calendar and to-dos. Open the app and try again."
        case .guests: "This involves guests, so make the change in Moneta. You can choose there who gets an email."
        case .noCall: "You have no calls left today."
        case .gone: "That to-do isn't in Moneta anymore."
        case .goneEvent: "That event isn't in Moneta anymore."
        case .readOnly: "That event is on a calendar you can't change."
        case .wrongScope: "That change doesn't work for only this part of a repeating event. Change it in Moneta."
        case .noPlaces: "Moneta can't remind you at a place yet."
        case .noRepeat: "Moneta can't repeat it that way from Siri. Set the repeat in the app."
        }
    }
}

@MainActor enum SiriData {
    private static let freshening = Duration.seconds(3)
    static let sending = Duration.seconds(5)

    static func read() async throws {
        if EventStore.fixture == nil, await moneta.backend.signedOut {
            siriIndex.clear()
            throw SiriError.signedOut
        }
        await eventStore.readSaved()
        await todoStore.readSaved()
        _ = await eventStore.finishDrawing()
    }

    static func readCalendars() async throws {
        try await read()
        guard eventStore.loaded.calendars.isEmpty, EventStore.fixture == nil else { return }
        await work(atMost: sending) { _ = await eventStore.refreshInBackground() }
        _ = await eventStore.finishDrawing()
    }

    static func freshen() async throws {
        try await read()
        guard EventStore.fixture == nil else { return }
        await work(atMost: freshening) {
            async let events = eventStore.refreshInBackground()
            async let todos: Void = todoStore.load()
            _ = await (events, todos)
        }
        guard !eventStore.loaded.calendars.isEmpty else { throw SiriError.unloaded }
        _ = await eventStore.finishDrawing()
    }

    static func add(_ edit: EventEdit, in calendar: CalendarListEntry) async throws -> Event {
        guard let id = eventStore.add(edit, in: calendar) else { throw SiriError.unsaved }
        try await sendEvents()
        guard let saved = eventStore.loaded.events.first(where: { $0.id == id }) else { throw SiriError.unsaved }
        return saved
    }

    static func sendEvents() async throws {
        let refusals = eventStore.refusals, asking = eventStore.mailing != nil
        defer { siriIndex.update() }
        await eventStore.finishSending(within: sending)
        guard eventStore.refusals > refusals else { return }
        guard !asking, eventStore.mailing != nil else { throw SiriError.unsaved }
        eventStore.mailing = nil
        throw SiriError.guests
    }

    static func sendTodos() async {
        await todoStore.finishSending(within: sending)
        siriIndex.update()
    }

    static func checkOff(_ id: String) async throws {
        guard todoStore.status == .loaded else { throw SiriError.unloaded }
        guard let open = todoStore.todos.first(where: { $0.id == id }) else { throw SiriError.gone }
        let finished = await todoStore.finish(id)
        let moved = todoStore.todos.first { $0.id == id }.map { $0.due != open.due } ?? true
        guard finished || moved else { throw SiriError.unsaved }
        widgetFeed.finish(id)
    }

    static var indexed: [CalendarEvent] {
        eventStore.rows(in: DateInterval(start: .now - 30 * 86400, duration: 120 * 86400)).filter { !$0.declined && !$0.fromHealth }
    }

    static func event(_ id: String) -> Event? {
        EventSpot(text: id).flatMap { eventStore.loaded.event($0, zone: eventStore.drawn.zone) }
    }

    static func repeating(_ spoken: Calendar.RecurrenceRule) throws -> Repeat {
        guard spoken.end == .never, let repeating = Repeat(spoken) else { throw SiriError.noRepeat }
        return repeating
    }

    static func times(_ start: Date, _ end: Date?, allDay: Bool) -> (start: Date, end: Date) {
        guard allDay else { return (start, end.map { max($0, start) } ?? start + preferences.eventLength) }
        let day = Calendar.current(in: eventStore.drawn.zone).dateInterval(of: .day, for: start)!
        return (day.start, max(end ?? day.end, day.end))
    }

    static func events(from start: Date, to end: Date) -> [CalendarEvent] {
        eventStore.rows(in: DateInterval(start: start, end: end)).filter { !$0.declined && !$0.done && $0.end > start }.inDayOrder
    }
}
