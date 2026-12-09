import Foundation

struct AccessToken: Sendable, Equatable {
    let value: String
    let expiresAt: Date
}

actor AccessTokenCache {
    static let refreshMargin: TimeInterval = 60

    private var tokens: [AccountID: AccessToken] = [:]
    private var inFlight: [AccountID: Task<Result<AccessToken, MonetaError>, Never>] = [:]
    private let mint: @Sendable (AccountID) async throws(MonetaError) -> AccessToken
    private let now: @Sendable () -> Date

    init(
        now: @escaping @Sendable () -> Date = { Date() },
        mint: @escaping @Sendable (AccountID) async throws(MonetaError) -> AccessToken
    ) {
        self.now = now
        self.mint = mint
    }

    func token(for account: AccountID) async throws(MonetaError) -> AccessToken {
        if let cached = tokens[account], cached.expiresAt.timeIntervalSince(now()) > Self.refreshMargin { return cached }
        if let pending = inFlight[account] { return try await pending.value.get() }
        let mint = mint
        let pending = Task<Result<AccessToken, MonetaError>, Never> {
            do throws(MonetaError) { return .success(try await mint(account)) } catch { return .failure(error) }
        }
        inFlight[account] = pending
        defer { inFlight[account] = nil }
        let token = try await pending.value.get()
        tokens[account] = token
        return token
    }

    func forget(_ account: AccountID) {
        tokens[account] = nil
    }

    func forgetAll() {
        tokens = [:]
    }
}
