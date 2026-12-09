import Foundation
import Synchronization

final class FakeCalendarProvider: CalendarProvider {
    enum Fault: Sendable { case transient, rejected, crashAfterApply }

    struct Stored: Codable {
        var event: Event
        var version: Int
        var isDeleted: Bool
    }

    struct State: Codable {
        var calendars: [CalendarEntry]
        var events: [EventID: Stored] = [:]
        var version = 0
        var cursorFloor = 0
    }

    static let account = AccountID("fake")!
    static let primary = CalendarEntry(
        id: CalendarID(account: account, remote: "primary"), name: "Primary", timeZone: .current, access: .owner, isPrimary: true
    )

    var account: AccountID { Self.account }
    private let state: Mutex<State>
    private let faults = Mutex<[Fault]>([])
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

    func failNext(_ fault: Fault) {
        faults.withLock { $0.append(fault) }
    }

    func expireCursors() {
        mutate { $0.cursorFloor = $0.version }
    }

    func event(_ id: EventID) -> Event? {
        state.withLock { $0.events[id].flatMap { $0.isDeleted ? nil : $0.event } }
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
                .filter { $0.event.calendar == calendar && $0.version > (since ?? -1) && !(since == nil && $0.isDeleted) }
                .sorted { $0.version < $1.version }
                .map { $0.isDeleted ? EventChanges.Change.removal($0.event.id) : .upsert($0.event, remoteID: $0.event.id.rawValue) }
            return EventChanges(changes: changes, cursor: SyncCursor(rawValue: String(state.version)), isFullResync: since == nil)
        }
    }

    func perform(_ op: ProviderOp) async throws(ProviderError) -> ProviderOutcome {
        let fault = faults.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        switch fault {
        case .transient: throw .transient("Injected transient fault")
        case .rejected: throw .rejected("Injected permanent fault")
        case .crashAfterApply, nil: break
        }
        let outcome = try apply(op)
        if fault == .crashAfterApply { throw .transient("Injected crash after apply") }
        return outcome
    }

    private func apply(_ op: ProviderOp) throws(ProviderError) -> ProviderOutcome {
        try mutate { state throws(ProviderError) in
            let existing = state.events[op.address.event]
            let event: Event
            switch op {
            case .insert(let inserted, _):
                guard existing?.isDeleted ?? true else { throw .alreadyExists }
                event = inserted
            case .patch(_, let patch, _):
                guard let existing, !existing.isDeleted else { throw .notFound }
                event = patch.applied(to: existing.event)
            case .delete:
                guard let existing else { throw .notFound }
                guard !existing.isDeleted else { throw .gone }
                event = existing.event
            }
            state.version += 1
            let isDeleted = if case .delete = op { true } else { false }
            state.events[event.id] = Stored(event: event, version: state.version, isDeleted: isDeleted)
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
