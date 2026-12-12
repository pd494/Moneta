import Foundation

private let heartbeat = Duration.seconds(20)
private let resyncEvery = Duration.seconds(300)
private let firstBackoff = Duration.seconds(1)
private let longestBackoff = Duration.seconds(30)

extension Moneta {
    package func watch(_ refresh: (JSON) async throws -> Void, onRetry: (any Error, Duration) -> Void) async throws {
        guard let session = try session.get() else { throw HTTPError(401, "signed out: run moneta auth login") }
        let url = backend.appending(path: "v1/socket")
        try requireSecure(url)
        var request = URLRequest(url: url)
        request.setValue("Bearer \(session)", forHTTPHeaderField: "Authorization")
        try await follow(request, onRetry: onRetry) { notice in
            let type = notice["type"]?.string
            guard ["hello", "resync", "calendarsDirty"].contains(type) else { return }
            if type == "hello" || notice["calendars"]?.string == "list" {
                let ids = try await calendars().filter { $0.selected == true }.map { JSON.string($0.id) }
                guard let account = try await accounts().first(where: { $0.kind == .google }) else { throw HTTPError(404, "no Google account is linked") }
                _ = try await backendSend("POST", "v1/accounts/\(account.id)/watch", body: ["calendars": .array(ids)], as: JSON.self)
            }
            try await refresh(notice)
        }
    }
}

func reconnects(after error: any Error) -> Bool {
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
            if (socket.response as? HTTPURLResponse)?.statusCode == 401 { throw HTTPError(401, "signed out: run moneta auth login") }
            guard reconnects(after: error) else { throw error }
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
