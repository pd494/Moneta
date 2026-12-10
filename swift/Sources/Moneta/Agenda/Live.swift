import Foundation

extension Moneta {
    package func watch(resyncEvery: Duration = .seconds(300), _ refresh: (JSON) async throws -> Void) async throws {
        guard let session else { throw HTTPError(401, "signed out: run moneta auth login") }
        let url = backend.appending(path: "v1/socket")
        try requireSecure(url)
        var request = URLRequest(url: url)
        request.setValue("Bearer \(session)", forHTTPHeaderField: "Authorization")
        try await follow(request, resyncEvery: resyncEvery) { notice in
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

func follow(_ request: URLRequest, heartbeat: Duration = .seconds(20), resyncEvery: Duration, _ handle: (JSON) async throws -> Void) async throws {
    var backoff = Duration.seconds(1)
    while true {
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        do {
            var resyncAt = ContinuousClock.now + resyncEvery
            while true {
                if case .string(let text) = try await receive(from: socket, heartbeat: heartbeat), text != "pong" {
                    try await handle(try JSONDecoder().decode(JSON.self, from: Data(text.utf8)))
                    backoff = .seconds(1)
                }
                if .now >= resyncAt {
                    try await handle(["type": .string("resync")])
                    resyncAt = .now + resyncEvery
                }
            }
        } catch where (error as? HTTPError)?.status != 401 {
            try await Task.sleep(for: backoff)
            backoff = min(backoff * 2, .seconds(30))
        }
    }
}

private func receive(from socket: URLSessionWebSocketTask, heartbeat: Duration) async throws -> URLSessionWebSocketTask.Message {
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
