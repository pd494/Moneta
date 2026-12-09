public enum AccountKind: String, Sendable, Hashable, Codable, CaseIterable {
    case google, microsoft, github, linear
}

public enum SignInProvider: String, Sendable, Hashable, CaseIterable {
    case google, microsoft

    public var kind: AccountKind {
        switch self {
        case .google: .google
        case .microsoft: .microsoft
        }
    }
}

public enum AccountStatus: String, Sendable, Hashable, Codable {
    case active, needsReauth
}

public struct Account: Sendable, Hashable, Identifiable {
    public let id: AccountID
    public let kind: AccountKind
    public let email: EmailAddress
    public let status: AccountStatus

    public init(id: AccountID, kind: AccountKind, email: EmailAddress, status: AccountStatus) {
        self.id = id
        self.kind = kind
        self.email = email
        self.status = status
    }
}
