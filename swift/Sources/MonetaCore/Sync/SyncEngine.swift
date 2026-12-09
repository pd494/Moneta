actor SyncEngine {
    private let store: Store
    private let provider: any CalendarProvider
    private let clock: SyncClock
    private var tail: Task<Void, Never>?

    init(store: Store, provider: any CalendarProvider, clock: SyncClock) {
        self.store = store
        self.provider = provider
        self.clock = clock
    }

    func drain() async throws(MonetaError) {
        _ = try await serially { () async throws(MonetaError) in try await self.sendDueOps() }
    }

    func sync() async throws(MonetaError) -> SyncReport {
        try await serially { () async throws(MonetaError) in
            let sent = try await self.sendDueOps()
            return SyncReport(sent: sent, pulled: try await self.pullCalendars())
        }
    }

    func sharing(of calendar: CalendarID) async throws(MonetaError) -> [AclRule] {
        do { return try await provider.sharing(of: calendar) } catch { throw error.monetaError }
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

    private func sendDueOps() async throws(MonetaError) -> Int {
        var blocked: Set<Lane> = []
        var sent = 0
        for entry in try await store.read({ try $0.outbox() }) {
            guard !blocked.contains(entry.lane), entry.isDue(at: clock.now()) else {
                blocked.insert(entry.lane)
                continue
            }
            let result: Result<ProviderOutcome, ProviderError>
            do {
                result = .success(try await provider.perform(entry.op))
            } catch .unauthorized(let error) {
                throw error
            } catch {
                result = .failure(error)
            }
            switch Settlement(entry.op, result) {
            case .confirmed(let outcome):
                try await store.sync { try $0.confirm(entry, outcome) }
                sent += 1
                continue
            case .retry(let retryAfter, let reason):
                let next = clock.retryDate(afterAttempt: entry.attempts + 1, retryAfter: retryAfter)
                try await store.sync { try $0.backOff(entry, until: next, reason: reason) }
            case .failed(let reason):
                try await store.sync { try $0.fail(entry, reason: reason) }
            }
            blocked.insert(entry.lane)
        }
        return sent
    }

    private func pullCalendars() async throws(MonetaError) -> Int {
        let account = provider.account
        var pulled = 0
        let listed: [CalendarEntry]
        do { listed = try await provider.calendars() } catch { throw error.monetaError }
        try await store.sync { try $0.replaceCalendars(listed, of: account) }
        for calendar in try await store.read({ try $0.calendars().map(\.id) }) where calendar.account == account {
            let cursor = try await store.read { try $0.cursor(of: calendar) }
            let changes = try await changes(in: calendar, after: cursor)
            let now = clock.now()
            try await store.sync { try $0.apply(changes, to: calendar, pulledAt: now) }
            pulled += changes.changes.count
        }
        return pulled
    }

    private func changes(in calendar: CalendarID, after cursor: SyncCursor?) async throws(MonetaError) -> EventChanges {
        do {
            return try await provider.changes(in: calendar, after: cursor)
        } catch .cursorExpired where cursor != nil {
            return try await changes(in: calendar, after: nil)
        } catch {
            throw error.monetaError
        }
    }
}
