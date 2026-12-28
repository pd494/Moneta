@MainActor public final class CalendarWrites {
    public typealias Change = LoadedCalendars.Change
    private var pending: [Int: (change: Change, write: Task<Void, Never>)] = [:]

    public init() {}

    public var changes: [Change] { pending.keys.sorted().compactMap { pending[$0]?.change } }

    @discardableResult public func enqueue(
        _ change: Change, at version: Int,
        call: @escaping @MainActor () async throws -> Void,
        complete: @escaping @MainActor ((any Error)?, [Change]) async -> Void
    ) -> Task<Void, Never> {
        let previous = pending.values.compactMap { change.overlaps($0.change) ? $0.write : nil }
        let write = Task {
            for task in previous { await task.value }
            guard !Task.isCancelled else { return }
            do {
                try await call()
                guard !Task.isCancelled else { return }
                pending[version] = nil
                await complete(nil, [])
            } catch {
                guard !Task.isCancelled else { return }
                pending[version] = nil
                let failed = [change] + cancelDependents(of: change, after: version)
                await complete(error, failed.reversed().map(\.reversed))
            }
        }
        pending[version] = (change, write)
        return write
    }

    private func cancelDependents(of change: Change, after version: Int) -> [Change] {
        var failed = [change]
        for key in pending.keys.sorted() where key > version {
            guard let next = pending[key], failed.contains(where: next.change.overlaps) else { continue }
            next.write.cancel()
            pending[key] = nil
            failed.append(next.change)
        }
        return Array(failed.dropFirst())
    }

    public func cancelAll() {
        pending.values.forEach { $0.write.cancel() }
        pending = [:]
    }
}
