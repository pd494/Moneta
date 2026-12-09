import Foundation

public struct SyncStatus: Sendable, Hashable {
    public let pending: Int
    public let backingOff: Int
    public let failed: Int
    public let lastPull: [CalendarID: Date]

    public init(pending: Int, backingOff: Int, failed: Int, lastPull: [CalendarID: Date]) {
        self.pending = pending
        self.backingOff = backingOff
        self.failed = failed
        self.lastPull = lastPull
    }
}

public struct SyncReport: Sendable, Hashable {
    public let sent: Int
    public let pulled: Int

    public init(sent: Int, pulled: Int) {
        self.sent = sent
        self.pulled = pulled
    }
}
