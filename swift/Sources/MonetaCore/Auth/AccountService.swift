import Foundation

struct AccountService: Sendable {
    let client: BackendClient
    let tokens: AccessTokenCache
    let presenter: any AuthorizationPresenter
    let googleCalendarAPI: URL?

    init(
        client: BackendClient, presenter: any AuthorizationPresenter, googleCalendarAPI: URL? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.presenter = presenter
        self.googleCalendarAPI = googleCalendarAPI
        tokens = AccessTokenCache(now: now) { account throws(MonetaError) in try await client.mintAccessToken(for: account) }
    }

    init(_ configuration: BackendConfiguration) {
        self.init(
            client: BackendClient(base: configuration.url, vault: configuration.vault), presenter: configuration.presenter,
            googleCalendarAPI: configuration.googleCalendarAPI
        )
    }

    func calendarProvider() async -> Result<(any CalendarProvider)?, MonetaError> {
        do throws(MonetaError) {
            guard try client.vault.load() != nil else { return .success(nil) }
            let accounts = try await client.me()
            guard let google = accounts.first(where: { $0.kind == .google }) else {
                return accounts.contains { $0.kind == .microsoft } ? .failure(.unsupported(.microsoftCalendars)) : .success(nil)
            }
            guard google.status == .active else { return .failure(.accountNeedsReauth(google.id)) }
            let base: URL
            if let googleCalendarAPI { base = googleCalendarAPI } else { base = try await client.googleCalendarAPI() }
            return .success(GoogleCalendarProvider(account: google.id, base: base, tokens: tokens, session: client.session))
        } catch {
            return .failure(error)
        }
    }

    func signIn(with provider: SignInProvider) async throws(MonetaError) -> [Account] {
        let callback = try await authorize { client.signInURL(provider, returning: $0) }
        guard case .session(let token) = callback else { throw .authorizationFailed("The backend did not return a session.") }
        try client.vault.save(token)
        return try await client.me()
    }

    func link(_ kind: AccountKind) async throws(MonetaError) -> Account {
        let callback = try await authorize { try await client.linkURL(kind, returning: $0) }
        guard case .account(let id) = callback else { throw .authorizationFailed("The backend did not return an account.") }
        guard let account = try await client.me().first(where: { $0.id == id }) else {
            throw .accountNotFound(id)
        }
        return account
    }

    func unlink(_ account: AccountID) async throws(MonetaError) {
        try await client.unlink(account)
        await tokens.forget(account)
    }

    func signOut() async throws(MonetaError) {
        try client.vault.clear()
        await tokens.forgetAll()
    }

    private func authorize(
        start: @escaping @Sendable (URL) async throws -> URL
    ) async throws(MonetaError) -> AuthorizationCallback {
        let url: URL
        do { url = try await presenter.authorize(start: start) } catch let error as MonetaError { throw error } catch {
            throw .authorizationFailed(error.localizedDescription)
        }
        switch AuthorizationCallback(url) {
        case .failed(let reason)?: throw .authorizationFailed(reason)
        case let callback?: return callback
        case nil: throw .authorizationFailed("The browser returned no result.")
        }
    }
}
