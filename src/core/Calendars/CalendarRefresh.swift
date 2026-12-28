import Foundation
import os

@MainActor public final class CalendarRefresh {
    private static let log = Logger(subsystem: "app.moneta", category: "events")
    private var connected = false
    private var next: ContinuousClock.Instant?

    public init() {}

    public func needsRefresh(at now: ContinuousClock.Instant = .now) -> Bool {
        if let next, now < next { return false }
        next = now + .seconds(connected ? 60 : 5)
        return true
    }

    public func watch(_ events: Events, todos: @escaping () async -> Void, refresh: @escaping () async throws -> Void) async throws {
        let updates = LiveUpdates(backend: events.service.backend, calendars: events.calendars)
        try await watch(subscribe: { try await updates.watch(todos: todos, $0, onRetry: $1) }, refresh: refresh)
    }

    func watch(
        subscribe: ((JSON) async throws -> Void, (any Error, Duration) -> Void) async throws -> Void,
        refresh: @escaping () async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        connected = false
        next = .now + .seconds(5)
        try await refresh()
        defer { if !Task.isCancelled { disconnect() } }
        try await subscribe({ _ in
            try Task.checkCancellation()
            connected = true
            next = .now + .seconds(60)
            try await refresh()
        }, { error, _ in
            guard !Task.isCancelled else { return }
            disconnect()
            Self.log.error("Reconnecting calendar updates: \(error.localizedDescription)")
        })
    }

    private func disconnect() {
        if connected { next = nil }
        connected = false
    }
}
