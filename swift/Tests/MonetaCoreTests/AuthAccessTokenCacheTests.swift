import Foundation
@testable import MonetaCore
import Synchronization
import Testing

struct AuthAccessTokenCacheTests {
    static let account = StubBackend.accountID
    static let other = AccountID("fedcba9876543210fedcba9876543210")!

    final class Mints: Sendable {
        private let count = Mutex(0)
        let lifetime: TimeInterval
        let clock: TestClock
        let delay: Duration

        init(clock: TestClock, lifetime: TimeInterval = 3600, delay: Duration = .zero) {
            self.clock = clock
            self.lifetime = lifetime
            self.delay = delay
        }

        var total: Int { count.withLock { $0 } }

        func mint(_ account: AccountID) async throws(MonetaError) -> AccessToken {
            let serial = count.withLock { value -> Int in value += 1; return value }
            try? await Task.sleep(for: delay)
            return AccessToken(value: "token-\(serial)", expiresAt: clock.now.addingTimeInterval(lifetime))
        }

        func cache() -> AccessTokenCache {
            AccessTokenCache(now: { [clock] in clock.now }) { account throws(MonetaError) in try await self.mint(account) }
        }
    }

    @Test
    func `a fresh token is reused`() async throws {
        let mints = Mints(clock: TestClock())
        let cache = mints.cache()

        let first = try await cache.token(for: Self.account)
        mints.clock.advance(3000)
        let second = try await cache.token(for: Self.account)

        #expect(first == second)
        #expect(mints.total == 1)
    }

    @Test
    func `a token is refreshed when under 60 seconds remain`() async throws {
        let mints = Mints(clock: TestClock())
        let cache = mints.cache()

        let first = try await cache.token(for: Self.account)
        mints.clock.advance(3600 - 61)
        #expect(try await cache.token(for: Self.account) == first)
        mints.clock.advance(2)
        let refreshed = try await cache.token(for: Self.account)

        #expect(refreshed.value == "token-2")
        #expect(mints.total == 2)
    }

    @Test
    func `concurrent callers share one mint`() async throws {
        let mints = Mints(clock: TestClock(), delay: .milliseconds(200))
        let cache = mints.cache()

        let values = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await cache.token(for: Self.account).value } }
            return try await group.reduce(into: []) { $0.append($1) }
        }

        #expect(Set(values) == ["token-1"])
        #expect(mints.total == 1)
    }

    @Test
    func `accounts do not share tokens`() async throws {
        let mints = Mints(clock: TestClock())
        let cache = mints.cache()

        let first = try await cache.token(for: Self.account)
        let second = try await cache.token(for: Self.other)

        #expect(first != second)
        #expect(mints.total == 2)
    }

    @Test
    func `a failed mint is not cached`() async throws {
        let attempts = Mutex(0)
        let cache = AccessTokenCache { account throws(MonetaError) in
            let attempt = attempts.withLock { value -> Int in value += 1; return value }
            if attempt == 1 { throw .accountNeedsReauth(account) }
            return AccessToken(value: "ok", expiresAt: Date.now + 3600)
        }

        await #expect(throws: MonetaError.accountNeedsReauth(Self.account)) { try await cache.token(for: Self.account) }
        #expect(try await cache.token(for: Self.account).value == "ok")
    }

    @Test
    func `forgetting an account forces a new mint`() async throws {
        let mints = Mints(clock: TestClock())
        let cache = mints.cache()

        _ = try await cache.token(for: Self.account)
        await cache.forget(Self.account)
        _ = try await cache.token(for: Self.account)

        #expect(mints.total == 2)
    }
}
