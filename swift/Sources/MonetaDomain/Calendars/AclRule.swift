public enum AclScope: Sendable, Hashable, Codable, LosslessStringConvertible {
    case user(EmailAddress)
    case group(EmailAddress)
    case domain(String)
    case `default`

    public init?(_ description: String) {
        let parts = description.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts.count, parts.first?.lowercased()) {
        case (1, "default"), (1, "public"):
            self = .default
        case (2, "user"):
            guard let email = EmailAddress(parts[1]) else { return nil }
            self = .user(email)
        case (2, "group"):
            guard let email = EmailAddress(parts[1]) else { return nil }
            self = .group(email)
        case (2, "domain"):
            guard Self.isDomain(parts[1]) else { return nil }
            self = .domain(parts[1].lowercased())
        default:
            if let email = EmailAddress(description) {
                self = .user(email)
            } else if Self.isDomain(description) {
                self = .domain(description.lowercased())
            } else {
                return nil
            }
        }
    }

    private static func isDomain(_ text: String) -> Bool {
        text.contains(".") && !text.hasPrefix(".") && !text.contains(where: { $0 == "@" || $0 == ":" || $0.isWhitespace })
    }

    public init(from decoder: any Decoder) throws { self = try decoder.decodeString(Self.init) }
    public func encode(to encoder: any Encoder) throws { try encoder.encodeString(description) }

    public var description: String {
        switch self {
        case .user(let email): "user:\(email)"
        case .group(let email): "group:\(email)"
        case .domain(let name): "domain:\(name)"
        case .default: "default"
        }
    }
}

public struct AclRule: Sendable, Hashable, Codable {
    public let scope: AclScope
    public var role: AccessRole

    public init(scope: AclScope, role: AccessRole) {
        self.scope = scope
        self.role = role
    }
}
