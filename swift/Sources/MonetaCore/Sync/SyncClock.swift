import Foundation

struct SyncClock: Sendable {
    static let live = SyncClock(now: { .now }, jitter: { .random(in: 0.5...1) })
    static let firstDelay: TimeInterval = 2
    static let longestDelay: TimeInterval = 3600

    let now: @Sendable () -> Date
    let jitter: @Sendable () -> Double

    func retryDate(afterAttempt attempt: Int, retryAfter: TimeInterval?) -> Date {
        let backoff = min(Self.longestDelay, Self.firstDelay * pow(2, Double(attempt - 1))) * jitter()
        return now().addingTimeInterval(retryAfter ?? backoff)
    }
}
