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
        // The app leaves out kinds it does not know, such as one that the server stopped linking and has not deleted yet.
        let known = (me["accounts"] as? [Object] ?? []).filter { ($0["kind"] as? String).flatMap(AccountKind.init) != nil }
        let expected = known.compactMap { $0["id"] as? String }
        let actual = try await google.moneta.backend.accounts().map(\.id)
        #expect(!actual.isEmpty)
        #expect(actual.sorted() == expected.sorted())
    }

    @Test func signInExchangesTheCodeFromTheLoopbackCallback() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "moneta-e2e-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: file) }
        let moneta = Moneta(backend: google.backend, sessionFile: file)
        let (starts, sink) = AsyncStream.makeStream(of: URL.self)
        let signIn = Task { try await moneta.backend.signIn { sink.yield($0) } }
        let start = try #require(await starts.first { _ in true })
        let returnURL = try loopback(start)

        #expect(try await URLSession.shared.data(from: start).1.url?.host() == "accounts.google.com")
        let stray = try await URLSession.shared.data(from: returnURL.deletingLastPathComponent().appending(path: "favicon.ico")).1
        #expect((stray as? HTTPURLResponse)?.statusCode == 404)
        try await answer(returnURL, [URLQueryItem(name: "code", value: fakeCode)])

        await #expect { try await signIn.value } throws: { ($0 as? HTTPError)?.status == 401 }
        #expect(!FileManager.default.fileExists(atPath: file))

        try await moneta.backend.store("mt_e2e.token")
        #expect(try String(contentsOfFile: file, encoding: .utf8) == "mt_e2e.token")
        #expect(try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int == 0o600)
        try await moneta.backend.signOut()
        #expect(!FileManager.default.fileExists(atPath: file))
        try await moneta.backend.store("mt_e2e.token")
        try await moneta.backend.signOutEverywhere()
        #expect(!FileManager.default.fileExists(atPath: file))
    }

    @Test func linkConfirmsTheAccountWithTheCodeFromTheLoopbackCallback() async throws {
        let (starts, sink) = AsyncStream.makeStream(of: URL.self)
        let link = Task { try await google.moneta.backend.link(.zoom) { sink.yield($0) } }
        let returnURL = try loopback(try #require(await starts.first { _ in true }))
        try await answer(returnURL, [URLQueryItem(name: "account", value: String(repeating: "0", count: 32)), URLQueryItem(name: "code", value: fakeCode)])
        await #expect { try await link.value } throws: { ($0 as? HTTPError)?.status == 403 }
    }
}

private func loopback(_ start: URL) throws -> URL {
    let value = URLComponents(url: start, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "return" }?.value
    let url = try #require(value.flatMap { URL(string: $0) })
    #expect(url.host() == "127.0.0.1")
    return url
}

private func answer(_ url: URL, _ items: [URLQueryItem]) async throws {
    #expect((try await URLSession.shared.data(from: url.appending(queryItems: items)).1 as? HTTPURLResponse)?.statusCode == 200)
}

private let fakeCode = String(repeating: "0", count: 64) + "." + String(repeating: "A", count: 43)
