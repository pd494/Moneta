public struct CalendarID: Sendable, Hashable, Codable {
    public let account: AccountID
    public let remote: String

    public init(account: AccountID, remote: String) {
        self.account = account
        self.remote = remote
    }
}
