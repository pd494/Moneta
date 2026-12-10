import Foundation
import Network
import Synchronization
import Testing

@testable import Moneta

actor Notices {
    var types: [String] = []

    func add(_ notice: JSON) { types.append(notice["type"]?.string ?? "?") }
}

func serve(_ onConnect: @escaping @Sendable (Int, NWConnection) -> Void) async throws -> (NWListener, URL) {
    let options = NWProtocolWebSocket.Options()
    options.autoReplyPing = true
    let parameters = NWParameters.tcp
    parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
    let listener = try NWListener(using: parameters, on: .any)
    let count = Mutex(0)
    listener.newConnectionHandler = { connection in
        connection.start(queue: .global())
        onConnect(count.withLock { $0 += 1; return $0 - 1 }, connection)
    }
    let port: NWEndpoint.Port = try await withCheckedThrowingContinuation { continuation in
        listener.stateUpdateHandler = { state in
            if case .ready = state, let port = listener.port { continuation.resume(returning: port) }
            if case .failed(let error) = state { continuation.resume(throwing: error) }
        }
        listener.start(queue: .global())
    }
    return (listener, URL(string: "ws://127.0.0.1:\(port)")!)
}

func say(_ text: String, on connection: NWConnection) {
    let context = NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
    connection.send(content: Data(text.utf8), contentContext: context, completion: .idempotent)
}

func answerPingsWithTodoNews(on connection: NWConnection) {
    connection.receiveMessage { data, _, _, error in
        guard error == nil else { return }
        if data.map({ String(decoding: $0, as: UTF8.self) }) == "ping" {
            say("pong", on: connection)
            say(#"{"type":"records"}"#, on: connection)
        }
        answerPingsWithTodoNews(on: connection)
    }
}

@Test(.timeLimit(.minutes(1))) func followReconnectsAfterADropAndAfterSilenceAndResyncsOnATimerThroughOtherNews() async throws {
    let (listener, url) = try await serve { index, connection in
        say(#"{"type":"hello"}"#, on: connection)
        switch index {
        case 0: DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { connection.cancel() }
        case 1: break
        default: answerPingsWithTodoNews(on: connection)
        }
    }
    defer { listener.cancel() }
    let seen = Notices()
    let following = Task {
        try await follow(URLRequest(url: url), heartbeat: .milliseconds(200), resyncEvery: .seconds(1)) { if $0["type"]?.string != "records" { await seen.add($0) } }
    }
    defer { following.cancel() }
    for _ in 0..<300 where await seen.types.count < 4 { try await Task.sleep(for: .milliseconds(100)) }
    #expect(await seen.types == ["hello", "hello", "hello", "resync"])
}

@Test(.timeLimit(.minutes(1))) func followReconnectsAfterAGoogleErrorAndStopsWhenSignedOut() async throws {
    let (listener, url) = try await serve { _, connection in say(#"{"type":"hello"}"#, on: connection) }
    defer { listener.cancel() }
    let calls = Mutex(0)
    let following = Task {
        try await follow(URLRequest(url: url), resyncEvery: .seconds(300)) { _ in
            let call = calls.withLock { $0 += 1; return $0 }
            throw HTTPError(call == 1 ? 503 : 401, "test")
        }
    }
    await #expect(throws: HTTPError.self) { try await following.value }
    #expect(calls.withLock { $0 } == 2)
}

@Test func watchRefusesToSendTheBearerOverHTTPToARemoteHost() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "moneta-watch-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: file) }
    let moneta = Moneta(backend: URL(string: "http://moneta.example.com")!, sessionFile: file)
    try await moneta.store("secret")
    do {
        try await moneta.watch { _ in }
        Issue.record("watch connected over http")
    } catch {
        #expect((error as? HTTPError)?.status == 400)
    }
}
