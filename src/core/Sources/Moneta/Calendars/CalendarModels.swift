public enum Role: String, Codable, Sendable, CaseIterable, Comparable {
    case none, freeBusyReader, reader, writer, owner

    public static func < (one: Role, other: Role) -> Bool {
        allCases.firstIndex(of: one)! < allCases.firstIndex(of: other)!
    }
}

public struct Reminder: Codable, Hashable, Sendable {
    public enum Method: String, Codable, Sendable {
        case popup, email
    }

    public let method: Method
    public let minutes: Int

    public init?(argument: String) {
        let parts = argument.split(separator: ":")
        guard parts.count == 2, let method = Method(rawValue: String(parts[0])), let minutes = Int(parts[1]) else { return nil }
        self.method = method
        self.minutes = minutes
    }
}

package struct CalendarNotification: Codable, Equatable {
    package enum Kind: String, Codable {
        case eventCreation, eventChange, eventCancellation, eventResponse, agenda
    }

    package let type: Kind
    package let method: String
}

public struct CalendarListEntry: Codable, Equatable, Sendable {
    package struct NotificationSettings: Codable, Equatable {
        package let notifications: [CalendarNotification]
    }

    public let id: String
    public let summary: String
    package let summaryOverride: String?
    package let description: String?
    package let timeZone: String?
    package let colorId: String?
    public let backgroundColor: String?
    package let foregroundColor: String?
    public let defaultReminders: [Reminder]?
    package let notificationSettings: NotificationSettings?
    public let accessRole: Role?
    public let selected: Bool?
    public let primary: Bool?
    package let hidden: Bool?
    public internal(set) var account: String?

    public var name: String { summaryOverride ?? summary }

    public var writable: Bool { accessRole == .owner || accessRole == .writer }

    func owned(by account: String?) -> CalendarListEntry {
        var entry = self
        entry.account = account
        return entry
    }
}

package struct Palette: Codable {
    package struct Swatch: Codable {
        package let background: String
        package let foreground: String
    }

    package let calendar: [String: Swatch]
    package let event: [String: Swatch]
}

package struct Setting: Codable {
    package let id: String
    package let value: String
}

package struct AclRule: Codable {
    package enum ScopeType: String, Codable {
        case `default`, user, group, domain
    }

    package struct Scope: Codable {
        package let type: ScopeType
        package let value: String?

        package var ruleID: String { value.map { "\(type.rawValue):\($0)" } ?? type.rawValue }
    }

    package let id: String
    package let role: Role
    package let scope: Scope
}

extension AclRule.Scope {
    package init?(argument: String) {
        let parts = argument.split(separator: ":", maxSplits: 1)
        if argument == "default" {
            self.init(type: .default, value: nil)
        } else if parts.count == 2, let type = AclRule.ScopeType(rawValue: String(parts[0])), type != .default {
            self.init(type: type, value: String(parts[1]))
        } else {
            self.init(type: .user, value: argument)
        }
    }
}
