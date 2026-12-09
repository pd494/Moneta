import Foundation
import Synchronization

public enum FakeFault: Sendable, Hashable {
    case transient
    case throttled(retryAfter: TimeInterval)
    case rejected
    case crashAfterApply
}

final class FakeCalendarProvider: CalendarProvider {
    struct Stored: Codable {
        var event: Event
        var version: Int
        var isDeleted: Bool
        var previousCalendar: CalendarID?

        func change(in calendar: CalendarID) -> EventChanges.Change {
            if event.calendar != calendar { return .removal(event.id) }
            return switch (isDeleted, event.role) {
            case (true, .exception(let series, let originalStart)):
                .cancelledOccurrence(OccurrenceKey(series: series, originalStart: originalStart))
            case (true, _): .removal(event.id)
            case (false, _): .upsert(event, remoteID: event.id.rawValue)
            }
        }
    }

    struct State: Codable {
        var calendars: [CalendarEntry]
        var rules: [String: [AclRule]] = [:]
        var events: [EventID: Stored] = [:]
        var version = 0
        var cursorFloor = 0
    }

    static let account = AccountID("fake")!
    static let primary = CalendarEntry(
        id: CalendarID(account: account, remote: "primary"), name: "Primary", timeZone: .current, access: .owner, isPrimary: true
    )

    var account: AccountID { Self.account }
    let state: Mutex<State>
    private let faults = Mutex<[FakeFault]>([])
    private let requests = Mutex<[ProviderOp]>([])
    private let file: URL?

    init(file: URL?, calendars: [CalendarEntry] = [FakeCalendarProvider.primary]) throws(MonetaError) {
        self.file = file
        let saved: State?
        do {
            saved = try file.flatMap { try? Data(contentsOf: $0) }.map { try JSONDecoder().decode(State.self, from: $0) }
        } catch {
            throw .storage("The fake provider file is not readable: \(error)")
        }
        state = Mutex(saved ?? State(calendars: calendars))
    }

    var performed: [ProviderOp] { requests.withLock { $0 } }

    func failNext(_ fault: FakeFault, times: Int = 1) {
        faults.withLock { $0 += repeatElement(fault, count: times) }
    }

    func expireCursors() {
        mutate { state in
            state.version += 1
            state.cursorFloor = state.version
        }
    }

    func cancelRemotely(_ key: OccurrenceKey) {
        mutate { state in
            guard let series = state.events[key.series]?.event else { return }
            state.version += 1
            let exception = Event(
                id: .generate(), calendar: series.calendar, role: .exception(of: series.id, originalStart: key.originalStart),
                title: series.title, time: series.time
            )
            state.events[exception.id] = Stored(event: exception, version: state.version, isDeleted: true)
        }
    }

    func event(_ id: EventID) -> Event? {
        state.withLock { $0.events[id].flatMap { $0.isDeleted ? nil : $0.event } }
    }

    func deliverRemotely(_ event: Event) {
        mutate { state in
            state.version += 1
            state.events[event.id] = Stored(event: event, version: state.version, isDeleted: false)
        }
    }

    func mutateRemotely(_ id: EventID, _ change: (inout Event) -> Void) {
        mutate { state in
            guard var stored = state.events[id] else { return }
            change(&stored.event)
            state.version += 1
            stored.version = state.version
            state.events[id] = stored
        }
    }

    func calendars() async throws(ProviderError) -> [CalendarEntry] {
        state.withLock { $0.calendars }
    }

    func changes(in calendar: CalendarID, after cursor: SyncCursor?) async throws(ProviderError) -> EventChanges {
        try state.withLock { state throws(ProviderError) in
            let since = cursor.flatMap { Int($0.rawValue) }
            if let since, since < state.cursorFloor { throw .cursorExpired }
            let changes = state.events.values
                .filter { ($0.event.calendar == calendar || $0.previousCalendar == calendar) && $0.version > (since ?? -1) }
                .sorted { $0.version < $1.version }
                .map { $0.change(in: calendar) }
                .filter { change in if since == nil, case .removal = change { false } else { true } }
            return EventChanges(changes: changes, cursor: SyncCursor(rawValue: String(state.version)), isFullResync: since == nil)
        }
    }

    func perform(_ op: ProviderOp) async throws(ProviderError) -> ProviderOutcome {
        requests.withLock { $0.append(op) }
        let fault = faults.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        switch fault {
        case .transient: throw .transient("Injected transient fault")
        case .throttled(let seconds): throw .transient("Injected throttle", retryAfter: seconds)
        case .rejected: throw .rejected("Injected permanent fault")
        case .crashAfterApply, nil: break
        }
        let outcome = try apply(op)
        if fault == .crashAfterApply { throw .transient("Injected crash after apply") }
        return outcome
    }

    private func apply(_ op: ProviderOp) throws(ProviderError) -> ProviderOutcome {
        try mutate { state throws(ProviderError) in
            let existing = op.address.flatMap { state.events[$0.event] }
            let event: Event
            var movedFrom: CalendarID?
            switch op {
            case .calendar(let calendarOp):
                try state.apply(calendarOp)
                return .calendars(state.calendars, account: Self.account)
            case .insert(let inserted, _):
                guard existing?.isDeleted ?? true else { throw .alreadyExists }
                guard inserted.kind.canBeCreated else { throw .rejected("Google cannot create \(inserted.kind.name) events.") }
                event = try FakeGoogleRules.accept(inserted, existing: nil, guestsChanged: true, in: state.calendars)
            case .patch(_, let patch, _):
                guard let existing, !existing.isDeleted else { throw .notFound }
                event = try FakeGoogleRules.accept(
                    patch.applied(to: existing.event), existing: existing.event,
                    guestsChanged: patch.fields.contains(.attendees), in: state.calendars
                )
            case .respond(_, let response):
                guard let existing, !existing.isDeleted else { throw .notFound }
                guard existing.event.selfAttendee != nil else { throw .rejected("You are not a guest of this event.") }
                event = existing.event.responding(response)
            case .delete:
                guard let existing else { throw .notFound }
                guard !existing.isDeleted else { throw .gone }
                event = existing.event
            case .move(_, let destination, _):
                guard let existing, !existing.isDeleted else { throw .notFound }
                guard state.calendars.contains(where: { $0.id == destination }) else {
                    throw .rejected("No calendar has the id \(destination.remote).")
                }
                if existing.event.calendar != destination { movedFrom = existing.event.calendar }
                event = existing.event.moved(to: destination)
            }
            state.version += 1
            let isDeleted = if case .delete = op { true } else { false }
            state.events[event.id] = Stored(
                event: event, version: state.version, isDeleted: isDeleted,
                previousCalendar: movedFrom ?? existing?.previousCalendar
            )
            return isDeleted ? .removed(event.id) : .event(event, remoteID: event.id.rawValue)
        }
    }

    private func mutate<T, E: Error>(_ change: (inout State) throws(E) -> T) throws(E) -> T {
        try state.withLock { state throws(E) in
            let result = try change(&state)
            if let file, let data = try? JSONEncoder().encode(state) {
                try? data.write(to: file, options: .atomic)
            }
            return result
        }
    }
}
