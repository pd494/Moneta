import Foundation
@testable import MonetaCore
import Testing

struct AuthMonetaTests {
    static let id = StubBackend.accountID
    static let token = StubBackend.token
    static let linkedID = AccountID("fedcba9876543210fedcba9876543210")!

    static func meBody(linked: Bool) -> String {
        let github = linked ? #",{"id":"\#(linkedID)","kind":"github","email":"ada@example.com","status":"active"}"# : ""
        return #"{"userKey":"k","identity":"google:1","accounts":[{"id":"\#(id)","kind":"google","email":"ada@example.com","status":"active"}\#(github)]}"#
    }

    private func open(
        _ backend: StubBackend, vault: MemoryVault = MemoryVault(), presenter: ScriptedPresenter
    ) async throws -> Moneta {
        let service = AccountService(client: backend.client(vault: vault), presenter: presenter)
        return try await Moneta.open(store: Store(file: nil), provider: nil, accountService: service)
    }

    @Test
    func `signing in stores the session and lists the accounts`() async throws {
        let backend = StubBackend { _ in (200, Self.meBody(linked: false)) }
        let vault = MemoryVault()
        let presenter = ScriptedPresenter { _ in URL(string: "moneta://auth?session=\(Self.token.rawValue)")! }
        let moneta = try await open(backend, vault: vault, presenter: presenter)

        let accounts = try await moneta.signIn(with: .microsoft)

        #expect(accounts.map(\.id) == [Self.id])
        #expect(try vault.load() == Self.token)
        #expect(presenter.startURLs.map(\.path) == ["/v1/oauth/microsoft/start"])
        #expect(presenter.startURLs.first?.query()?.contains("intent=signin&return=moneta://auth") == true)
    }

    @Test
    func `a denied sign-in fails and stores nothing`() async throws {
        let backend = StubBackend { _ in (200, Self.meBody(linked: false)) }
        let vault = MemoryVault()
        let presenter = ScriptedPresenter { _ in URL(string: "moneta://auth?error=access_denied")! }
        let moneta = try await open(backend, vault: vault, presenter: presenter)

        await #expect(throws: MonetaError.authorizationFailed("access_denied")) { try await moneta.signIn(with: .google) }
        #expect(try vault.load() == nil)
    }

    @Test
    func `a sign-in that returns an account instead of a session fails`() async throws {
        let backend = StubBackend { _ in (200, Self.meBody(linked: false)) }
        let presenter = ScriptedPresenter { _ in URL(string: "moneta://auth?account=\(Self.id)")! }
        let moneta = try await open(backend, presenter: presenter)

        await #expect(throws: MonetaError.authorizationFailed("The backend did not return a session.")) {
            try await moneta.signIn(with: .google)
        }
    }

    @Test
    func `linking presents the ticket URL and returns the new account`() async throws {
        let ticketURL = "http://stub.test/v1/oauth/github/start?intent=link"
        let backend = StubBackend { request in
            request.url.path.hasSuffix("link-ticket") ? (200, #"{"url":"\#(ticketURL)"}"#) : (200, Self.meBody(linked: true))
        }
        let presenter = ScriptedPresenter { _ in URL(string: "moneta://auth?account=\(Self.linkedID)")! }
        let moneta = try await open(backend, vault: MemoryVault(Self.token), presenter: presenter)

        let account = try await moneta.link(.github)

        #expect(account.id == Self.linkedID)
        #expect(account.kind == .github)
        #expect(presenter.startURLs.map(\.absoluteString) == [ticketURL])
    }

    @Test
    func `linking without a session fails before the browser opens`() async throws {
        let backend = StubBackend { _ in (200, "{}") }
        let presenter = ScriptedPresenter { _ in URL(string: "moneta://auth")! }
        let moneta = try await open(backend, presenter: presenter)

        await #expect(throws: MonetaError.signedOut) { try await moneta.link(.github) }
        #expect(backend.requests.isEmpty)
    }

    @Test
    func `unlinking deletes the account on the backend`() async throws {
        let backend = StubBackend { _ in (204, "") }
        let moneta = try await open(backend, vault: MemoryVault(Self.token), presenter: ScriptedPresenter { $0 })

        try await moneta.unlink(Self.linkedID)

        #expect(backend.requests.map(\.method) == ["DELETE"])
        #expect(backend.requests.map(\.url.path) == ["/v1/accounts/\(Self.linkedID)"])
    }

    @Test
    func `signing out forgets the session and later calls report signed out`() async throws {
        let backend = StubBackend { _ in (200, Self.meBody(linked: false)) }
        let vault = MemoryVault(Self.token)
        let moneta = try await open(backend, vault: vault, presenter: ScriptedPresenter { $0 })

        #expect(try await moneta.accounts().count == 1)
        try await moneta.signOut()

        #expect(try vault.load() == nil)
        await #expect(throws: MonetaError.signedOut) { try await moneta.accounts() }
    }

    @Test
    func `the fake configuration has no accounts`() async throws {
        let moneta = try await Moneta.open(.inMemoryFake)

        await #expect(throws: MonetaError.unsupported(.accounts)) { try await moneta.accounts() }
    }
}
