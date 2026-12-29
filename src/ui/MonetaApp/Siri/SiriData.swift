import Foundation
import Moneta

enum SiriError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut, noCalendar, unsaved, noCall, gone

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Open Moneta and sign in first."
        case .noCalendar: "There's no calendar to add events to. Open Moneta to connect one."
        case .unsaved: "Moneta couldn't save that. Try again in the app."
        case .noCall: "You have no calls left today."
        case .gone: "That to-do isn't in Moneta anymore."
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
