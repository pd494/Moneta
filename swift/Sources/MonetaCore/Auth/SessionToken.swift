public struct SessionToken: Sendable, Hashable {
    public let rawValue: String

    public init?(_ rawValue: String) {
        let parts = rawValue.dropFirst(3).split(separator: ".", omittingEmptySubsequences: false)
        guard rawValue.hasPrefix("mt_"), parts.count == 2, parts.allSatisfy({ !$0.isEmpty }),
              !rawValue.contains(where: \.isWhitespace) else { return nil }
        self.rawValue = rawValue
    }
}
