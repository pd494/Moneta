import Moneta
import SwiftUI
import os

@MainActor let calendarStore = CalendarStore()

@MainActor @Observable final class CalendarStore {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "calendars")

    private(set) var arriving: [CalendarListEntry] = []
    private(set) var unreachable: Set<String> = []
    private var sharing: [String: Pending<[AclRule], AclRule>] = [:]
    @ObservationIgnored private(set) lazy var changes = makeChanges()
    @ObservationIgnored private var writes: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var session = 0

    private var mine: CalendarListEntry? { eventStore.loaded.calendars.first { $0.primary == true && !eventStore.isOutlook($0.id) } }
    var canAdd: Bool { mine != nil }

    func me(on calendar: CalendarListEntry) -> String? {
        eventStore.loaded.calendars.first { $0.primary == true && $0.account == calendar.account }?.id
    }

    func edit(_ calendar: CalendarListEntry, _ edit: CalendarEdit) {
        changes.add(CalendarChange(calendar, .edit(edit)))
        eventStore.update()
    }

    func renewChanges() {
        changes = makeChanges()
        changes.stop()
    }

    private func makeChanges() -> CalendarChanges {
        CalendarChanges(EventStore.fixture == nil ? database : LocalDatabase()) { change in
            if EventStore.fixture == nil { try await change.send(to: moneta.calendars) }
        } done: { [unowned self] change, error in
            if let error {
                Self.log.error("Changing a calendar failed: \(error.localizedDescription)")
                eventStore.failure = Self.failure(of: change)
            } else if case .remove = change.call {
                sharing[change.calendar] = nil
            }
            eventStore.update()
        }
    }

    private static func failure(of change: CalendarChange) -> String {
        switch change.call {
        case .edit: "Couldn't save the change."
        case .remove(.delete): "Couldn't delete the calendar."
        case .remove(.unsubscribe): "Couldn't unsubscribe."
        }
    }

    func create(name: String, color: String) {
        let zone = eventStore.drawn.zone
        let calendar = CalendarListEntry(id: UUID().uuidString, name: name, color: color, role: .owner)
        add(
            calendar,
            call: { [account = mine?.account] in try await moneta.calendars.on(account).create(name: name, color: color, timeZone: zone) },
            failed: { _ in "Couldn't create the calendar." })
    }

    func subscribe(to id: String, name: String, added: @escaping () -> Void = {}) {
        if changes.withdrawRemoval(of: id) { eventStore.update() }
        if let listed = eventStore.loaded.calendars.first(where: { $0.id.lowercased() == id.lowercased() }) {
            if !eventStore.isShown(listed) { eventStore.toggle(listed) }
            return added()
        }
        guard !arriving.contains(where: { $0.id == id }) else { return }
        add(
            CalendarListEntry(id: id, name: name, color: CalendarColor.usual.hex, role: .reader),
            call: { [account = mine?.account] in try await moneta.calendars.on(account).subscribe(id) },
            failed: { Events.gone($0) ? "Couldn't find a calendar at that address." : "Couldn't add the calendar." },
            added: added)
    }

    private func add(
        _ calendar: CalendarListEntry, call: @escaping @Sendable () async throws -> CalendarListEntry,
        failed: @escaping (any Error) -> String, added: @escaping () -> Void = {}
    ) {
        let started = session
        let account = mine?.account
        let previous = writes[calendar.id]
        arriving.append(calendar)
        Task {
            await previous?.value
            await changes.finishSending()
            do {
                let listed = try await EventStore.fixture == nil ? call() : calendar
                guard session == started else { return }
                changes.forget(listed.id)
                eventStore.update(refreshing: true) { synced in
                    let others = synced.calendars.filter { $0.account == account && $0.id != listed.id }
                    synced.add(.calendars(others + [listed], account: account))
                }
                if !eventStore.isShown(listed) { eventStore.toggle(listed) }
                added()
            } catch {
                guard session == started else { return }
                Self.log.error("Adding a calendar failed: \(error.localizedDescription)")
                eventStore.failure = failed(error)
            }
            arriving.removeAll { $0.id == calendar.id }
        }
    }

    func remove(_ calendar: CalendarListEntry) {
        guard let removal = calendar.removal(for: me(on: calendar)) else { return }
        changes.add(CalendarChange(calendar, .remove(removal)))
        eventStore.update()
    }

    func people(on calendar: CalendarListEntry) -> [AclRule]? {
        let hidden = [me(on: calendar)?.lowercased(), calendar.id.lowercased()]
        return sharing[calendar.id]?.shown.filter { $0.scope.value == nil || !hidden.contains($0.scope.value?.lowercased()) }
    }

    func share(_ calendar: CalendarListEntry, _ rule: AclRule) {
        let id = calendar.id
        sharing[id]?.add(rule)
        write(id, failure: "Couldn't change who can see this calendar.") {
            try await moneta.calendars.on(calendar.account).share(id, rule)
        } done: { [self] saved in
            sharing[id]?.finishFirst(kept: saved)
        }
    }

    func loadSharing(of calendar: CalendarListEntry) async {
        let id = calendar.id
        let started = session
        unreachable.remove(id)
        do {
            var rules: [AclRule]
            var write: Task<Void, Never>?
            repeat {
                write = writes[id]
                await write?.value
                rules = try await Self.rules(of: calendar)
            } while writes[id] != write
            guard session == started else { return }
            if EventStore.fixture != nil, sharing[id] != nil { return }
            sharing[id, default: Pending([]) { $0.applying($1) }].saved = rules
        } catch {
            guard session == started, !Task.isCancelled else { return }
            Self.log.error("Loading who can see a calendar failed: \(error.localizedDescription)")
            if sharing[id] == nil { unreachable.insert(id) }
        }
    }

    private static func rules(of calendar: CalendarListEntry) async throws -> [AclRule] {
        #if DEBUG
        if EventStore.launchFixture != nil { return CardFixture.sharing }
        #endif
        if demoMode.on { return [] }
        return try await moneta.calendars.on(calendar.account).sharing(calendar.id)
    }

    private func write(
        _ id: String, failure: String, call: @escaping @Sendable () async throws -> Void, done: @escaping (Bool) -> Void
    ) {
        let started = session
        let previous = writes[id]
        writes[id] = Task {
            await previous?.value
            guard session == started else { return }
            do {
                if EventStore.fixture == nil { try await call() }
                guard session == started else { return }
                done(true)
            } catch {
                guard session == started else { return }
                Self.log.error("Changing a calendar failed: \(error.localizedDescription)")
                eventStore.failure = failure
                done(false)
            }
        }
    }

    func clear() {
        session += 1
        writes.values.forEach { $0.cancel() }
        writes = [:]
        sharing = [:]
        changes.stop()
        arriving = []
        unreachable = []
    }
}
