actor SyncEngine {
    private let store: Store
    private let provider: Result<(any CalendarProvider)?, MonetaError>
    private let todos: TodoSync?
    private let clock: SyncClock
    private var tail: Task<Void, Never>?

    init(
        store: Store, provider: Result<(any CalendarProvider)?, MonetaError>, records: (any RecordsBackend)?, clock: SyncClock
    ) {
        self.store = store
        self.provider = provider
        todos = records.map { TodoSync(store: store, backend: $0) }
        self.clock = clock
    }

    func drain() async throws(MonetaError) {
        if let failure = try await serially({ () async throws(MonetaError) in try await self.sendDueOps() }).failure {
            throw failure
        }
    }

    func sync() async throws(MonetaError) -> SyncReport {
        try await serially { () async throws(MonetaError) in
            let (sent, failure) = try await self.sendDueOps()
            let records: Result<Int, MonetaError>
            do throws(MonetaError) { records = .success(try await self.todos?.pull() ?? 0) } catch { records = .failure(error) }
            let events = try await self.pullCalendars()
            if let failure { throw failure }
            return SyncReport(sent: sent, pulled: try events + records.get())
        }
    }

    func ask<Answer: Sendable>(
        _ question: @Sendable (any CalendarProvider) async throws -> Answer
    ) async throws(MonetaError) -> Answer {
        guard let provider = try provider.get() else { throw .provider("No account is connected.") }
        do {
            return try await question(provider)
        } catch let error as ProviderError {
            throw error.monetaError
        } catch {
            throw .provider(String(describing: error))
        }
    }

    private func serially<T: Sendable>(
        _ job: @escaping @Sendable () async throws(MonetaError) -> T
    ) async throws(MonetaError) -> T {
        let previous = tail
        let current = Task { () async -> Result<T, MonetaError> in
            await previous?.value
            do throws(MonetaError) { return .success(try await job()) } catch { return .failure(error) }
        }
        tail = Task { _ = await current.value }
        return try await current.value.get()
    }

    private func sendDueOps() async throws(MonetaError) -> (sent: Int, failure: MonetaError?) {
        var blocked: Set<Lane> = []
        var sent = 0
        var failure: MonetaError?
        for entry in try await store.read({ try $0.outbox() }) {
            guard !blocked.contains(entry.lane), entry.isDue(at: clock.now()) else {
                blocked.insert(entry.lane)
                continue
            }
            do throws(MonetaError) {
                let confirmed = switch entry.op {
                case .provider(let op): try await send(op, of: entry)
                case .record(let patch): try await send(patch, of: entry)
                }
                if confirmed { sent += 1 } else { blocked.insert(entry.lane) }
            } catch {
                failure = failure ?? error
                blocked.insert(entry.lane)
            }
        }
        return (sent, failure)
    }

    private func send(_ op: ProviderOp, of entry: OutboxEntry) async throws(MonetaError) -> Bool {
        guard let provider = try provider.get() else { return false }
        let result: Result<ProviderOutcome, ProviderError>
        do {
            result = .success(try await provider.perform(op))
        } catch .unauthorized(let error) {
            throw error
        } catch {
            result = .failure(error)
        }
        return try await settle(entry, Settlement(op, result)) { try $0.confirm(entry, $1) }
    }

    private func send(_ patch: RecordPatch, of entry: OutboxEntry) async throws(MonetaError) -> Bool {
        guard let todos else { return false }
        return try await settle(entry, try await todos.send(patch)) { try $0.acknowledge(entry, patch, seq: $1) }
    }

    private func settle<Outcome>(
        _ entry: OutboxEntry, _ settlement: Settlement<Outcome>,
        confirm: @escaping @Sendable (SyncTransaction, Outcome) throws -> Void
    ) async throws(MonetaError) -> Bool {
        switch settlement {
        case .confirmed(let outcome):
            try await store.sync { try confirm($0, outcome) }
            return true
        case .retry(let retryAfter, let reason):
            let next = clock.retryDate(afterAttempt: entry.attempts + 1, retryAfter: retryAfter)
            try await store.sync { try $0.backOff(entry, until: next, reason: reason) }
        case .failed(let reason):
            try await store.sync { try $0.fail(entry, reason: reason) }
        }
        return false
    }

    private func pullCalendars() async throws(MonetaError) -> Int {
        guard let provider = try provider.get() else { return 0 }
        let account = provider.account
        var pulled = 0
        let listed: [CalendarEntry]
        do { listed = try await provider.calendars() } catch { throw error.monetaError }
        try await store.sync { try $0.replaceCalendars(listed, of: account) }
        for calendar in try await store.read({ try $0.calendars().map(\.id) }) where calendar.account == account {
            let cursor = try await store.read { try $0.cursor(of: calendar) }
            let changes = try await changes(in: calendar, after: cursor, from: provider)
            let now = clock.now()
            try await store.sync { try $0.apply(changes, to: calendar, pulledAt: now) }
            pulled += changes.changes.count
        }
        return pulled
    }

    private func changes(
        in calendar: CalendarID, after cursor: SyncCursor?, from provider: any CalendarProvider
    ) async throws(MonetaError) -> EventChanges {
        do {
            return try await provider.changes(in: calendar, after: cursor)
        } catch .cursorExpired where cursor != nil {
            return try await changes(in: calendar, after: nil, from: provider)
        } catch {
            throw error.monetaError
        }
    }
}
