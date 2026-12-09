import Foundation

extension AccessRole {
    init?(googleRole: String) {
        switch googleRole {
        case "owner": self = .owner
        case "writer", "writerWithoutPrivateAccess": self = .writer
        case "reader": self = .reader
        case "freeBusyReader": self = .freeBusyReader
        default: return nil
        }
    }
}

struct GoogleAclPage {
    let rules: [AclRule]
    let nextPageToken: String?

    init(json: Data) throws(ProviderError) {
        let wire = try GoogleJSON.decode(ListWire.self, from: json)
        rules = (wire.items ?? []).compactMap(\.rule)
        nextPageToken = wire.nextPageToken
    }
}

enum GoogleAclWrite {
    static func insert(_ rule: AclRule) -> Data {
        let (type, value) = rule.scope.wire
        let scope: [String: Any] = ["type": type].merging(value.map { ["value": $0] } ?? [:]) { $1 }
        return body(["role": rule.role.rawValue, "scope": scope])
    }

    static func role(_ role: AccessRole) -> Data {
        body(["role": role.rawValue])
    }

    static func ruleID(_ scope: AclScope) -> String {
        let (type, value) = scope.wire
        return value.map { "\(type):\($0)" } ?? type
    }

    private static func body(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}

private extension AclScope {
    var wire: (type: String, value: String?) {
        switch self {
        case .user(let email): ("user", email.rawValue)
        case .group(let email): ("group", email.rawValue)
        case .domain(let name): ("domain", name)
        case .default: ("default", nil)
        }
    }
}

private struct ListWire: Decodable {
    let items: [RuleWire]?
    let nextPageToken: String?
}

private struct RuleWire: Decodable {
    struct Scope: Decodable {
        let type: String
        let value: String?
    }

    let scope: Scope
    let role: String

    var rule: AclRule? {
        guard let role = AccessRole(googleRole: role), let scope = scope.domain else { return nil }
        return AclRule(scope: scope, role: role)
    }
}

private extension RuleWire.Scope {
    var domain: AclScope? {
        switch (type, value) {
        case ("default", _): .default
        case ("user", let value?): EmailAddress(value).map(AclScope.user)
        case ("group", let value?): EmailAddress(value).map(AclScope.group)
        case ("domain", let value?): .domain(value)
        default: nil
        }
    }
}
