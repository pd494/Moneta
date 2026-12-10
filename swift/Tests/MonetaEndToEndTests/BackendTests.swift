import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession))
struct BackendTests {
    let google: Google

    init() async throws {
        google = try await Google()
    }

    @Test func accountsMatchTheBackend() async throws {
        let me = try await request("GET", google.backend.appending(path: "v1/me"), bearer: google.session).object
        var expected: [String] = []
        for entry in me["accounts"] as? [Object] ?? [] {
            if let id = entry["id"] as? String { expected.append(id) }
        }
        var actual: [String] = []
        for account in try await google.moneta.accounts() { actual.append(account.id) }
        #expect(!actual.isEmpty)
        #expect(actual.sorted() == expected.sorted())
    }

    @Test func signInStoresTheSessionFromTheLoopbackCallback() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "moneta-e2e-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: file) }
        let moneta = Moneta(backend: google.backend, sessionFile: file)

        let (starts, sink) = AsyncStream.makeStream(of: URL.self)
        let signIn = Task { try await moneta.signIn { sink.yield($0) } }
        var started: URL?
        for await url in starts {
            started = url
            break
        }
        let start = try #require(started)
        let queryItems = URLComponents(url: start, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let returnURL = try #require(queryItems.first { $0.name == "return" }?.value.flatMap { URL(string: $0) })
        #expect(returnURL.host() == "127.0.0.1")

        let redirected = try await URLSession.shared.data(from: start).1
        #expect(redirected.url?.host() == "accounts.google.com")

        let stray = try await URLSession.shared.data(from: returnURL.deletingLastPathComponent().appending(path: "favicon.ico")).1
        #expect((stray as? HTTPURLResponse)?.statusCode == 404)

        var callback = URLComponents(url: returnURL, resolvingAgainstBaseURL: false)!
        callback.queryItems = [URLQueryItem(name: "session", value: "mt_e2e.token")]
        let answered = try await URLSession.shared.data(from: callback.url!).1
        #expect((answered as? HTTPURLResponse)?.statusCode == 200)

        switch await signIn.result {
        case .success: Issue.record("a fake session was accepted by the backend")
        case .failure(let error): #expect((error as? HTTPError)?.status == 401)
        }
        #expect(!FileManager.default.fileExists(atPath: file))

        try await moneta.store("mt_e2e.token")
        #expect(try String(contentsOfFile: file, encoding: .utf8) == "mt_e2e.token")
        #expect(try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int == 0o600)

        try await moneta.signOut()
        #expect(!FileManager.default.fileExists(atPath: file))
    }
}
