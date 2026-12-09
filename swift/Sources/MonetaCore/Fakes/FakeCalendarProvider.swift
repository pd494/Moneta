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
            return switch (isDeleted, event.occurrenceID) {
            case (true, .instance(let key)): .cancelledOccurrence(key)
            case (true, .event(let id)): .removal(id)
            case (false, let id): .upsert(event, remoteID: id.stableID)
            }
        }
    }

    struct State: Codable {
        var calendars: [CalendarEntry]
        var rules: [String: [AclRule]] = [:]
        var events: [String: Stored] = [:]

        func live(_ target: OccurrenceID) -> Event? {
            guard let stored = events[target.stableID] else {
                guard case .instance(let key) = target else { return nil }
                return events[key.series.rawValue].flatMap { $0.isDeleted ? nil : $0.event.instance(at: key) }
            }
            return stored.isDeleted ? nil : stored.event
        }

        mutating func dropExceptions(of series: EventID) {
            events = events.filter { _, stored in
                guard case .instance(let key) = stored.event.occurrenceID else { return true }
                return key.series != series
            }
        }
        var version = 0
        var cursorFloor = 0
        var records = FakeRecords()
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
        guard let series = event(key.series) else { return }
        _ = try? apply(.delete(EventAddress(calendar: series.calendar, target: .instance(key)), notify: .none))
    }

    func event(_ id: EventID) -> Event? {
        state.withLock { $0.live(.event(id)) }
    }

    func deliverRemotely(_ event: Event) {
        mutate { state in
            state.version += 1
            state.events[event.occurrenceID.stableID] = Stored(event: event, version: state.version, isDeleted: false)
        }
    }

    func mutateRemotely(_ id: EventID, _ change: (inout Event) -> Void) {
        mutate { state in
            guard var stored = state.events[id.rawValue] else { return }
            change(&stored.event)
            state.version += 1
            stored.version = state.version
            state.events[id.rawValue] = stored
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
        let fault = try injectedFault()
        let outcome = try apply(op)
        if fault == .crashAfterApply { throw .transient("Injected crash after apply") }
        return outcome
    }

    func injectedFault() throws(ProviderError) -> FakeFault? {
        let fault = faults.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        switch fault {
        case .transient: throw .transient("Injected transient fault")
        case .throttled(let seconds): throw .transient("Injected throttle", retryAfter: seconds)
        case .rejected: throw .rejected("Injected permanent fault")
        case .crashAfterApply, nil: return fault
        }
    }

    private func apply(_ op: ProviderOp) throws(ProviderError) -> ProviderOutcome {
        try mutate { state throws(ProviderError) in
            let stored = op.address.flatMap { state.events[$0.target.stableID] }
            let existing = op.address.flatMap { state.live($0.target) }
            let event: Event
            var movedFrom: CalendarID?
            switch op {
            case .calendar(let calendarOp):
                try state.apply(calendarOp)
                return .calendars(state.calendars, account: Self.account)
            case .insert(let inserted, _):
                guard existing == nil else { throw .alreadyExists }
                guard inserted.kind.canBeCreated else { throw .rejected("Google cannot create \(inserted.kind.name) events.") }
                event = try FakeGoogleRules.accept(inserted, existing: nil, guestsChanged: true, in: state.calendars)
            case .patch(_, let patch, _):
                guard let existing else { throw .notFound }
                event = try FakeGoogleRules.accept(
                    patch.applied(to: existing), existing: existing,
                    guestsChanged: patch.fields.contains(.attendees), in: state.calendars
                )
            case .respond(_, let response):
                guard let existing else { throw .notFound }
                guard existing.selfAttendee != nil else { throw .rejected("You are not a guest of this event.") }
                event = existing.responding(response)
            case .delete(let address, _):
                guard stored?.isDeleted != true else { throw .gone }
                guard let existing else { throw .notFound }
                event = existing
                if case .event(let id) = address.target { state.dropExceptions(of: id) }
            case .move(_, let destination, _):
                guard let existing else { throw .notFound }
                guard state.calendars.contains(where: { $0.id == destination }) else {
                    throw .rejected("No calendar has the id \(destination.remote).")
                }
                if existing.calendar != destination { movedFrom = existing.calendar }
                event = existing.moved(to: destination)
            }
            state.version += 1
            let isDeleted = if case .delete = op { true } else { false }
            state.events[event.occurrenceID.stableID] = Stored(
                event: event, version: state.version, isDeleted: isDeleted,
                previousCalendar: movedFrom ?? stored?.previousCalendar
            )
            return isDeleted ? event.address.removal : .event(event, remoteID: event.occurrenceID.stableID)
        }
    }

    func mutate<T, E: Error>(_ change: (inout State) throws(E) -> T) throws(E) -> T {
        try state.withLock { state throws(E) in
            let result = try change(&state)
            if let file, let data = try? JSONEncoder().encode(state) {
                try? data.write(to: file, options: .atomic)
            }
            return result
        }
    }
}
