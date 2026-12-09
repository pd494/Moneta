import Foundation
@testable import MonetaCore
import Testing

struct AuthBackendClientTests {
    static let id = StubBackend.accountID
    static let meBody = """
        {"userKey":"k","identity":"google:1","accounts":[
        {"id":"\(id)","kind":"google","email":"Ada@Example.com","status":"needsReauth"},
        {"id":"fedcba9876543210fedcba9876543210","kind":"github","email":"ada@example.com","status":"active"}]}
        """

    @Test
    func `me lists accounts and sends the session as a bearer token`() async throws {
        let backend = StubBackend { _ in (200, Self.meBody) }

        let accounts = try await backend.client().me()

        #expect(accounts.map(\.kind) == [.google, .github])
        #expect(accounts.map(\.status) == [.needsReauth, .active])
        #expect(accounts[0].email.description == "ada@example.com")
        #expect(backend.requests.map(\.authorization) == ["Bearer \(StubBackend.token.rawValue)"])
        #expect(backend.requests.map(\.url.path) == ["/v1/me"])
    }

    @Test
    func `a missing session fails before any request`() async throws {
        let backend = StubBackend { _ in (200, Self.meBody) }

        await #expect(throws: MonetaError.signedOut) { try await backend.client(vault: MemoryVault()).me() }
        #expect(backend.requests.isEmpty)
    }

    struct Failure: Sendable, CustomTestStringConvertible {
        let status: Int
        let body: String
        let expected: MonetaError
        var testDescription: String { "\(status) \(body)" }

        static let all = [
            Failure(status: 401, body: #"{"error":"invalid session"}"#, expected: .signedOut),
            Failure(status: 409, body: #"{"reason":"needsReauth"}"#, expected: .accountNeedsReauth(AuthBackendClientTests.id)),
            Failure(status: 404, body: #"{"error":"account not found"}"#, expected: .accountNotFound(AuthBackendClientTests.id)),
            Failure(status: 403, body: #"{"error":"tokens for this account never leave the server"}"#,
                    expected: .backend("403 tokens for this account never leave the server")),
            Failure(status: 502, body: #"{"error":"provider unavailable"}"#, expected: .backend("502 provider unavailable")),
            Failure(status: 500, body: "oops", expected: .backend("500 unexpected response")),
        ]
    }

    @Test(arguments: Failure.all)
    func `minting a token maps HTTP failures to typed errors`(failure: Failure) async throws {
        let backend = StubBackend { _ in (failure.status, failure.body) }

        await #expect(throws: failure.expected) { try await backend.client().mintAccessToken(for: Self.id) }
    }

    @Test
    func `a 401 anywhere means signed out`() async throws {
        let backend = StubBackend { _ in (401, #"{"error":"invalid session"}"#) }

        await #expect(throws: MonetaError.signedOut) { try await backend.client().me() }
        await #expect(throws: MonetaError.signedOut) { try await backend.client().unlink(Self.id) }
    }

    @Test
    func `minting reads the expiry as epoch milliseconds`() async throws {
        let backend = StubBackend { _ in (200, #"{"accessToken":"ya29.x","expiresAt":1790000000000}"#) }

        let token = try await backend.client().mintAccessToken(for: Self.id)

        #expect(token == AccessToken(value: "ya29.x", expiresAt: Date(timeIntervalSince1970: 1_790_000_000)))
        #expect(backend.requests.map(\.method) == ["POST"])
        #expect(backend.requests.map(\.url.path) == ["/v1/accounts/\(Self.id)/token"])
    }

    @Test
    func `a link ticket request carries the return URL and yields the start URL`() async throws {
        let start = "http://localhost:8787/v1/oauth/github/start?intent=link&ticket=t&return=http://127.0.0.1:5/cb"
        let backend = StubBackend { _ in (200, #"{"url":"\#(start)"}"#) }

        let url = try await backend.client().linkURL(.github, returning: URL(string: "http://127.0.0.1:5/cb")!)

        #expect(url.absoluteString == start)
        #expect(backend.requests.map(\.url.path) == ["/v1/oauth/github/link-ticket"])
        #expect(String(decoding: backend.requests[0].body, as: UTF8.self) == #"{"return":"http:\/\/127.0.0.1:5\/cb"}"#)
    }

    @Test
    func `unlinking sends a DELETE for the account`() async throws {
        let backend = StubBackend { _ in (204, "") }

        try await backend.client().unlink(Self.id)

        #expect(backend.requests.map(\.method) == ["DELETE"])
        #expect(backend.requests.map(\.url.path) == ["/v1/accounts/\(Self.id)"])
    }

    @Test(arguments: [
        ("http://127.0.0.1:50321/cb", "http://localhost:8787/v1/oauth/google/start?intent=signin&return=http://127.0.0.1:50321/cb"),
        ("moneta://auth", "http://localhost:8787/v1/oauth/google/start?intent=signin&return=moneta://auth"),
    ])
    func `the sign-in start URL names the provider and the return URL`(returnURL: String, expected: String) {
        let client = BackendClient(base: BackendConfiguration.localhost, vault: MemoryVault())

        #expect(client.signInURL(.google, returning: URL(string: returnURL)!).absoluteString == expected)
    }
}
