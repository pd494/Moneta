@_exported import MonetaDomain
import Foundation

public final class Moneta: Sendable {
    public enum Configuration: Sendable {
        case device(directory: URL)
        case fake(file: URL)
        case inMemoryFake
    }

    private let store: Store
    private let provider: (any CalendarProvider)?

    private init(store: Store, provider: (any CalendarProvider)?) {
        self.store = store
        self.provider = provider
    }

    public static func open(_ configuration: Configuration) async throws -> Moneta {
        switch configuration {
        case .device(let directory):
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw MonetaError.storage(String(describing: error))
            }
            return try await open(store: Store(file: directory.appending(path: "moneta.sqlite")), provider: nil)
        case .fake(let file):
            let database = file.deletingPathExtension().appendingPathExtension("sqlite")
            return try await open(store: Store(file: database), provider: FakeCalendarProvider(file: file))
        case .inMemoryFake:
            return try await open(store: Store(file: nil), provider: FakeCalendarProvider(file: nil))
        }
    }

    static func open(store: Store, provider: (any CalendarProvider)?) async throws(MonetaError) -> Moneta {
        if let provider {
            let calendars: [CalendarEntry]
            do { calendars = try await provider.calendars() } catch { throw .provider(String(describing: error)) }
            try await store.sync { try $0.replaceCalendars(calendars, of: provider.account) }
        }
        return Moneta(store: store, provider: provider)
    }

    @discardableResult
    public func send(_ command: Command) async throws -> Receipt {
        let receipt = try await store.send { transaction in
            let plan = try Planner.plan(command, in: transaction.snapshot(for: command), ids: .random)
            let receipt = ReceiptID("r\(EventID.generate())")!
            try transaction.append(plan, receipt: receipt)
            return Receipt(id: receipt, created: plan.created, canUndo: plan.undo != nil)
        }
        try await syncNow()
        return receipt
    }

    public func syncNow() async throws {
        guard let provider else { return }
        try await OutboxDrain(store: store, provider: provider).run()
    }

    public func agenda(in range: DateInterval) -> AsyncStream<Agenda> {
        let zone = TimeZone.current
        return store.observe { try $0.agenda(in: range, zone: zone) }
    }

    public func event(_ id: EventID) -> AsyncStream<Occurrence?> {
        store.observe { try $0.occurrence(id) }
    }

    public func calendars() -> AsyncStream<[CalendarEntry]> {
        store.observe { reader in
            try reader.calendars().sorted { ($0.isPrimary ? 0 : 1, $0.name) < ($1.isPrimary ? 0 : 1, $1.name) }
        }
    }
}
