package enum Role: String, Codable {
    case none, freeBusyReader, reader, writer, owner
}

package struct Reminder: Codable {
    package enum Method: String, Codable {
        case popup, email
    }

    package let method: Method
    package let minutes: Int

    package init?(argument: String) {
        let parts = argument.split(separator: ":")
        guard parts.count == 2, let method = Method(rawValue: String(parts[0])), let minutes = Int(parts[1]) else { return nil }
        self.method = method
        self.minutes = minutes
    }
}

package struct CalendarNotification: Codable {
    package enum Kind: String, Codable {
        case eventCreation, eventChange, eventCancellation, eventResponse, agenda
    }

    package let type: Kind
    package let method: String
}

package struct CalendarListEntry: Codable {
    package struct NotificationSettings: Codable {
        package let notifications: [CalendarNotification]
    }

    package let id: String
    package let summary: String
    package let summaryOverride: String?
    package let description: String?
    package let timeZone: String?
    package let colorId: String?
    package let backgroundColor: String?
    package let foregroundColor: String?
    package let defaultReminders: [Reminder]?
    package let notificationSettings: NotificationSettings?
    package let accessRole: Role?
    package let selected: Bool?
    package let primary: Bool?
    package let hidden: Bool?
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
