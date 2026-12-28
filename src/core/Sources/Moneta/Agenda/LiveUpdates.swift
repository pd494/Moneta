import Foundation
import os

private let log = Logger(subsystem: "app.moneta", category: "live updates")
private let watchLimit = 200
private let heartbeat = Duration.seconds(20)
private let resyncEvery = Duration.seconds(300)
private let firstBackoff = Duration.seconds(1)
private let longestBackoff = Duration.seconds(30)

package struct LiveUpdates: Sendable {
    let backend: Backend
    let calendars: Calendars

    package func watch(todos: (() async -> Void)? = nil, _ refresh: (JSON) async throws -> Void, onRetry: (any Error, Duration) -> Void) async throws {
        try await follow(backend.socketRequest(), onRetry: onRetry) { notice in
            let type = notice["type"]?.string
            if let todos, ["hello", "resync", "records"].contains(type) { await todos() }
            guard ["hello", "resync", "calendarsDirty", "accountNeedsReauth"].contains(type) else { return }
            if type == "hello" || notice["calendars"]?.string == "list" {
                try await register()
            }
            try await refresh(notice)
        }
    }

    func register() async throws {
        _ = try await backend.accounts()
        var failures: [any Error] = []
        let accounts = try await backend.calendarAccounts()
        for account in accounts {
            do {
                try await register(account.id)
            } catch {
                log.error("Watching account \(account.id) failed: \(error.localizedDescription)")
                failures.append(error)
            }
        }
        if let failure = failures.first(where: Self.reconnects) ?? (failures.count == accounts.count ? failures.first : nil) { throw failure }
    }

    private func register(_ account: String) async throws {
        let listed = try await calendars.on(account).list()
        let ids = listed.filter { $0.accessRole != .freeBusyReader }.prefix(watchLimit).map { JSON.string($0.id) }
        _ = try await backend.request("POST", "v1/accounts/\(account)/watch", body: ["calendars": .array(ids)], as: JSON.self)
    }

    static func reconnects(after error: any Error) -> Bool {
        if let error = error as? HTTPError { return (500..<600).contains(error.status) }
        return error is URLError
    }

    private func follow(_ request: URLRequest, onRetry: (any Error, Duration) -> Void, _ onNotice: (JSON) async throws -> Void) async throws {
        var backoff = firstBackoff
        while true {
            let socket = URLSession.shared.webSocketTask(with: request)
            socket.resume()
            defer { socket.cancel(with: .goingAway, reason: nil) }
            do {
                var resyncAt = ContinuousClock.now + resyncEvery
                while true {
                    if case .string(let text) = try await receive(from: socket), text != "pong" {
                        try await onNotice(JSONDecoder().decode(JSON.self, from: Data(text.utf8)))
                        backoff = firstBackoff
                    }
                    if .now >= resyncAt {
                        try await onNotice(["type": .string("resync")])
                        resyncAt = .now + resyncEvery
                    }
                }
            } catch {
                if (socket.response as? HTTPURLResponse)?.statusCode == 401 { throw Backend.signedOut }
                guard Self.reconnects(after: error) else { throw error }
                onRetry(error, backoff)
                try await Task.sleep(for: backoff)
                backoff = min(backoff * 2, longestBackoff)
            }
        }
    }

    private func receive(from socket: URLSessionWebSocketTask) async throws -> URLSessionWebSocketTask.Message {
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: URLSessionWebSocketTask.Message.self) { group in
                group.addTask { try await socket.receive() }
                group.addTask {
                    try await Task.sleep(for: heartbeat)
                    try await socket.send(.string("ping"))
                    try await Task.sleep(for: heartbeat)
                    socket.cancel(with: .goingAway, reason: nil)
                    throw URLError(.timedOut)
                }
                defer { group.cancelAll() }
                return try await group.next()!
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}
