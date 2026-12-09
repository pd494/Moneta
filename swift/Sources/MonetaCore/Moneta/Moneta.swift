@_exported import MonetaDomain
import Foundation

public final class Moneta: Sendable {
    public enum Configuration: Sendable {
        case device(directory: URL, backend: BackendConfiguration)
        case fake(file: URL, faults: [FakeFault] = [])
        case inMemoryFake
    }

    private let store: Store
    private let engine: Result<SyncEngine?, MonetaError>
    private let accountService: AccountService?

    private init(store: Store, engine: Result<SyncEngine?, MonetaError>, accountService: AccountService?) {
        self.store = store
        self.engine = engine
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
            return try await open(store: Store(file: database), provider: provider)
        case .inMemoryFake:
            return try await open(store: Store(file: nil), provider: FakeCalendarProvider(file: nil))
        }
    }

    static func open(store: Store, accountService: AccountService) async -> Moneta {
        let provider = await accountService.calendarProvider()
        return Moneta(
            store: store, engine: provider.map { $0.map { SyncEngine(store: store, provider: $0, clock: .live) } },
            accountService: accountService
        )
    }

    static func open(
        store: Store, provider: (any CalendarProvider)?, clock: SyncClock = .live, accountService: AccountService? = nil
    ) async throws(MonetaError) -> Moneta {
        if let provider {
            let calendars: [CalendarEntry]
            do { calendars = try await provider.calendars() } catch { throw .provider(String(describing: error)) }
            try await store.sync { try $0.replaceCalendars(calendars, of: provider.account) }
        }
        return Moneta(
            store: store, engine: .success(provider.map { SyncEngine(store: store, provider: $0, clock: clock) }),
            accountService: accountService
        )
    }

    @discardableResult
    public func send(_ command: Command) async throws -> Receipt {
        let receipt = try await store.send { transaction in
            let plan = try Planner.plan(command, in: transaction.snapshot(for: command), ids: .random)
            let receipt = ReceiptID("r\(EventID.generate())")!
            try transaction.append(plan, receipt: receipt)
            return Receipt(id: receipt, created: plan.created, canUndo: plan.undo != nil)
        }
        try await engine.get()?.drain()
        return receipt
    }

    @discardableResult
    public func syncNow() async throws -> SyncReport {
        try await engine.get()?.sync() ?? SyncReport(sent: 0, pulled: 0)
    }

    public func sharing(of calendar: CalendarID) async throws -> [AclRule] {
        guard let engine = try engine.get() else { throw MonetaError.provider("No account is connected.") }
        return try await engine.sharing(of: calendar)
    }

    public func retry(_ op: OutboxItem.ID) async throws {
        try await store.send { try $0.retry(op) }
        try await engine.get()?.drain()
    }

    public func drop(_ op: OutboxItem.ID) async throws {
        try await store.send { try $0.drop(op) }
        try await engine.get()?.drain()
    }

    public func status() -> AsyncStream<SyncStatus> {
        store.observe { try $0.status() }
    }

    public func outbox() -> AsyncStream<[OutboxItem]> {
        store.observe { try $0.outbox().compactMap(\.item) }
    }

    public func agenda(in range: DateInterval) -> AsyncStream<Agenda> {
        let zone = TimeZone.current
        return store.observe { try $0.agenda(in: range, zone: zone) }
    }

    public func event(_ id: EventID) -> AsyncStream<Occurrence?> {
        store.observe { try $0.occurrence(id) }
    }

    public func event(_ key: OccurrenceKey) -> AsyncStream<Occurrence?> {
        store.observe { try $0.occurrence(key) }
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
