import Foundation
@testable import MonetaCore
import Synchronization

struct RecordedRequest: Sendable {
    let method: String
    let url: URL
    let authorization: String?
    let body: Data
}

final class StubBackend: Sendable {
    typealias Reply = @Sendable (RecordedRequest) -> (status: Int, body: String)
    typealias Headers = @Sendable (RecordedRequest) -> [String: String]

    private static let all = Mutex<[String: StubBackend]>([:])
    static let accountID = AccountID("0123456789abcdef0123456789abcdef")!
    static let token = SessionToken("mt_" + String(repeating: "a", count: 64) + "." + String(repeating: "b", count: 43))!

    let base: URL
    private let reply: Reply
    private let headers: Headers
    private let log = Mutex<[RecordedRequest]>([])

    init(headers: @escaping Headers = { _ in [:] }, _ reply: @escaping Reply) {
        base = URL(string: "http://\(UUID().uuidString.lowercased()).test")!
        self.reply = reply
        self.headers = headers
        Self.all.withLock { $0[base.host()!] = self }
    }

    var requests: [RecordedRequest] { log.withLock { $0 } }

    var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    func client(vault: any SessionVault = MemoryVault(StubBackend.token)) -> BackendClient {
        BackendClient(base: base, vault: vault, session: session)
    }

    fileprivate static func answer(_ request: URLRequest) -> (status: Int, body: String, headers: [String: String]) {
        let stub = all.withLock { $0[request.url?.host() ?? ""] }
        guard let stub else { return (500, "{\"error\":\"no stub\"}", [:]) }
        let recorded = RecordedRequest(
            method: request.httpMethod ?? "GET", url: request.url!,
            authorization: request.value(forHTTPHeaderField: "Authorization"), body: request.bodyData
        )
        stub.log.withLock { $0.append(recorded) }
        let (status, body) = stub.reply(recorded)
        return (status, body, stub.headers(recorded))
    }
}

final class StubURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, body, headers) = StubBackend.answer(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension URLRequest {
    fileprivate var bodyData: Data {
        guard let stream = httpBodyStream else { return httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}

final class MemoryVault: SessionVault {
    private let stored: Mutex<SessionToken?>

    init(_ token: SessionToken? = nil) { stored = Mutex(token) }

    func load() throws(MonetaError) -> SessionToken? { stored.withLock { $0 } }
    func save(_ token: SessionToken) throws(MonetaError) { stored.withLock { $0 = token } }
    func clear() throws(MonetaError) { stored.withLock { $0 = nil } }
}

final class ScriptedPresenter: AuthorizationPresenter {
    private let respond: @Sendable (URL) -> URL
    private let started = Mutex<[URL]>([])

    init(respond: @escaping @Sendable (URL) -> URL) { self.respond = respond }

    var startURLs: [URL] { started.withLock { $0 } }

    func authorize(start: @escaping @Sendable (URL) async throws -> URL) async throws -> URL {
        let startURL = try await start(URL(string: "moneta://auth")!)
        started.withLock { $0.append(startURL) }
        return respond(startURL)
    }
}
