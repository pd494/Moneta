@MainActor public final class CalendarWrites {
    public typealias Change = LoadedCalendars.Change

    private struct Write {
        let change: Change
        var call: Task<Void, Never>?
        var unconfirmed: Set<LoadedCalendars.Source>
    }

    private var writes: [Int: Write] = [:]

    public init() {}

    public var changes: [Change] { writes.keys.sorted().compactMap { writes[$0]?.change } }

    public var sent: Set<Int> { Set(writes.filter { $0.value.call == nil }.keys) }

    @discardableResult public func enqueue(
        _ change: Change, at version: Int,
        call: @escaping @MainActor () async throws -> Void,
        complete: @escaping @MainActor ((any Error)?) -> Void
    ) -> Task<Void, Never> {
        let previous = writes.values.compactMap { change.overlaps($0.change) ? $0.call : nil }
        let task = Task {
            for task in previous { await task.value }
            guard !Task.isCancelled else { return }
            do {
                try await call()
                guard !Task.isCancelled else { return }
                writes[version]?.call = nil
                complete(nil)
            } catch {
                guard !Task.isCancelled else { return }
                writes[version] = nil
                cancelDependents(of: change, after: version)
                complete(error)
            }
        }
        writes[version] = Write(change: change, call: task, unconfirmed: change.sources)
        return task
    }

    public func confirm(_ sent: Set<Int>, by arrival: Events.Arrival) -> Bool {
        let before = writes.count
        for version in sent {
            guard var write = writes[version] else { continue }
            write.unconfirmed = write.unconfirmed.filter { !arrival.settles($0) }
            writes[version] = write.unconfirmed.isEmpty ? nil : write
        }
        return writes.count != before
    }

    private func cancelDependents(of change: Change, after version: Int) {
        var failed = [change]
        for key in writes.keys.sorted() where key > version {
            guard let next = writes[key], failed.contains(where: next.change.overlaps) else { continue }
            next.call?.cancel()
            writes[key] = nil
            failed.append(next.change)
        }
    }

    public func cancelAll() {
        writes.values.forEach { $0.call?.cancel() }
        writes = [:]
    }
}

extension Events.Arrival {
    fileprivate func settles(_ source: LoadedCalendars.Source) -> Bool {
        switch self {
        case .accounts(let ids):
            !ids.contains { $0 == source.account }
        case .unavailable:
            false
        case .calendars(let listed, let account):
            source.account == account && !listed.contains { $0.id == source.calendar }
        case .events(_, let calendar, let account), .changes(_, _, let calendar, let account):
            source == LoadedCalendars.Source(account: account, calendar: calendar)
        }
    }
}
