import Foundation
import MonetaCore
import Network

final class LoopbackListener: Sendable {
    static let callbackPath = "/cb"
    private static let resultNames: Set = ["session", "account", "error"]

    private let listener: NWListener
    private let states: AsyncStream<NWListener.State>
    private let callbacks: AsyncStream<URL>

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let (states, stateSink) = AsyncStream.makeStream(of: NWListener.State.self)
        let (callbacks, callbackSink) = AsyncStream.makeStream(of: URL.self)
        listener.stateUpdateHandler = { stateSink.yield($0) }
        listener.newConnectionHandler = { Self.serve($0, callbacks: callbackSink) }
        self.listener = listener
        self.states = states
        self.callbacks = callbacks
    }

    func start() async throws -> UInt16 {
        listener.start(queue: .global())
        for await state in states {
            switch state {
            case .ready:
                if let port = listener.port { return port.rawValue }
            case .failed(let error):
                throw MonetaError.authorizationFailed("Could not listen on 127.0.0.1: \(error)")
            case .cancelled:
                throw MonetaError.authorizationFailed("The local listener stopped.")
            default:
                continue
            }
        }
        throw MonetaError.authorizationFailed("The local listener stopped.")
    }

    func firstCallback(timeout: Duration) async throws -> URL {
        try await withThrowingTaskGroup(of: URL.self) { group in
            group.addTask {
                for await url in self.callbacks { return url }
                throw CancellationError()
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw MonetaError.authorizationFailed("Timed out waiting for the browser.")
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    func stop() {
        listener.cancel()
    }

    private static func serve(_ connection: NWConnection, callbacks: AsyncStream<URL>.Continuation) {
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
            let callback = data.flatMap(callbackURL)
            let status = callback == nil ? "404 Not Found" : "200 OK"
            let body = callback == nil ? "Not found." : page
            let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data((head + body).utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
            if let callback { callbacks.yield(callback) }
        }
    }

    private static func callbackURL(_ request: Data) -> URL? {
        let line = String(decoding: request.prefix { $0 != 0x0D && $0 != 0x0A }, as: UTF8.self)
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET",
              let url = URL(string: "http://127.0.0.1" + parts[1]), url.path == callbackPath,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.contains(where: { resultNames.contains($0.name) }) else { return nil }
        return url
    }

    private static let page = "<!doctype html><meta charset=utf-8><title>Moneta</title><p style=\"font-family:system-ui;margin:4em auto;max-width:24em\">You can close this tab and return to the terminal.</p>"
}
