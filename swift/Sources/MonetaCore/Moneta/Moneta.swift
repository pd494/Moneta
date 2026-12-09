@_exported import MonetaDomain
import Foundation

public final class Moneta: Sendable {
    public enum Configuration: Sendable {
        case device(directory: URL, backend: BackendConfiguration)
        case fake(file: URL, faults: [FakeFault] = [])
        case inMemoryFake
    }

    private let store: Store
    private let engine: SyncEngine
    private let clock: SyncClock
    private let accountService: AccountService?

    private init(store: Store, engine: SyncEngine, clock: SyncClock, accountService: AccountService?) {
        self.store = store
        self.engine = engine
        self.clock = clock
        self.accountService = accountService
    }

    public static func open(_ configuration: Configuration) async throws -> Moneta {
        switch configuration {
        case .device(let directory, let backend):
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw MonetaError.storage(String(describing: error))
            }
            return try await open(store: Store(file: directory.appending(path: "moneta.sqlite")), accountService: AccountService(backend))
        case .fake(let file, let faults):
            let database = file.deletingPathExtension().appendingPathExtension("sqlite")
            let provider = try FakeCalendarProvider(file: file)
            faults.forEach { provider.failNext($0) }
            return try await open(store: Store(file: database), provider: provider, records: provider)
        case .inMemoryFake:
            let provider = try FakeCalendarProvider(file: nil)
            return try await open(store: Store(file: nil), provider: provider, records: provider)
        }
    }

    static func open(store: Store, accountService: AccountService) async -> Moneta {
        let provider = await accountService.calendarProvider()
        let engine = SyncEngine(store: store, provider: provider, records: accountService.client, clock: .live)
        return Moneta(store: store, engine: engine, clock: .live, accountService: accountService)
    }

    static func open(
        store: Store, provider: (any CalendarProvider)?, records: (any RecordsBackend)? = nil, clock: SyncClock = .live,
        accountService: AccountService? = nil
    ) async throws(MonetaError) -> Moneta {
        if let provider {
            let calendars: [CalendarEntry]
            do { calendars = try await provider.calendars() } catch { throw .provider(String(describing: error)) }
            try await store.sync { try $0.replaceCalendars(calendars, of: provider.account) }
        }
        return Moneta(
            store: store, engine: SyncEngine(store: store, provider: .success(provider), records: records, clock: clock), clock: clock,
            accountService: accountService
        )
    }

    @discardableResult
    public func send(_ command: Command) async throws -> Receipt {
        let now = clock.now()
        let receipt = try await store.send { transaction in
            let plan = try Planner.plan(command, in: transaction.snapshot(for: command), ids: .random, now: now)
            let receipt = ReceiptID("r\(EventID.generate())")!
            try transaction.append(plan, receipt: receipt)
            return Receipt(id: receipt, created: plan.created, canUndo: plan.undo != nil)
        }
        try await engine.drain()
        return receipt
    }

    @discardableResult
    public func syncNow() async throws -> SyncReport {
        try await engine.sync()
    }

    public func sharing(of calendar: CalendarID) async throws -> [AclRule] {
        try await engine.ask { try await $0.sharing(of: calendar) }
    }

    public func freeBusy(_ query: FreeBusyQuery) async throws -> [FreeBusyEntry] {
        try await engine.ask { try await $0.freeBusy(query) }
    }

    public func settings() async throws -> ProviderSettings {
        try await engine.ask { try await $0.settings() }
    }

    public func palette() async throws -> ColorPalette {
        try await engine.ask { try await $0.colors() }
    }

    public func retry(_ op: OutboxItem.ID) async throws {
        try await store.send { try $0.retry(op) }
        try await engine.drain()
    }

    public func drop(_ op: OutboxItem.ID) async throws {
        try await store.send { try $0.drop(op) }
        try await engine.drain()
    }

    public func status() -> AsyncStream<SyncStatus> {
        store.observe { try $0.status() }
    }

    public func outbox() -> AsyncStream<[OutboxItem]> {
        store.observe { try $0.outbox().compactMap(\.item) }
    }

    public func agenda(in range: DateInterval) -> AsyncStream<Agenda> {
        let zone = TimeZone.current
        return store.observe { [clock] in try $0.agenda(in: range, zone: zone, now: clock.now()) }
    }

    public func blocks(of todo: TodoID) -> AsyncStream<[Occurrence]> {
        let zone = TimeZone.current
        return store.observe { try $0.blocks(zone: zone)[todo] ?? [] }
    }

    public func event(_ id: EventID) -> AsyncStream<Occurrence?> {
        store.observe { try $0.occurrence(id) }
    }

    public func event(_ key: OccurrenceKey) -> AsyncStream<Occurrence?> {
        store.observe { try $0.occurrence(key) }
    }

    public func todos(_ filter: TodoFilter = TodoFilter()) -> AsyncStream<[TodoItem]> {
        let zone = TimeZone.current
        return store.observe { [clock] reader in try reader.todoItems(filter, now: clock.now(), zone: zone) }
    }

    public func lists() -> AsyncStream<[TodoList]> {
        store.observe { try $0.records().sortedLists }
    }

    public func calendars() -> AsyncStream<[CalendarEntry]> {
        store.observe { reader in
            try reader.calendars().sorted { ($0.isPrimary ? 0 : 1, $0.name) < ($1.isPrimary ? 0 : 1, $1.name) }
        }
    }

    @discardableResult
    public func signIn(with provider: SignInProvider) async throws -> [Account] {
        try await service.signIn(with: provider)
    }

    @discardableResult
    public func link(_ kind: AccountKind) async throws -> Account {
        try await service.link(kind)
    }

    public func unlink(_ account: AccountID) async throws {
        try await service.unlink(account)
    }

    public func accounts() async throws -> [Account] {
        try await service.client.me()
    }

    public func signOut() async throws {
        try await service.signOut()
    }

    private var service: AccountService {
        get throws(MonetaError) {
            guard let accountService else { throw .unsupported(.accounts) }
            return accountService
        }
    }
}
