import Foundation

public enum Role: String, Codable, Sendable, CaseIterable, Comparable {
    case none, freeBusyReader, reader, writerWithoutPrivateAccess, writer, owner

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

public struct CalendarNotification: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case eventCreation, eventChange, eventCancellation, eventResponse, agenda
    }

    package let type: Kind
    package let method: String

    static func sent(_ kinds: Set<Kind>) -> [CalendarNotification] {
        Kind.allCases.filter(kinds.contains).map { CalendarNotification(type: $0, method: "email") }
    }
}

public struct CalendarListEntry: Codable, Equatable, Sendable, Identifiable {
    private static let personalDomains: Set = ["gmail.com", "googlemail.com", "icloud.com", "me.com", "yahoo.com", "outlook.com", "hotmail.com"]

    package struct NotificationSettings: Codable, Equatable, Sendable {
        package let notifications: [CalendarNotification]
    }

    public let id: String
    public private(set) var summary: String
    package private(set) var summaryOverride: String?
    public private(set) var description: String?
    public private(set) var timeZone: String?
    package private(set) var colorId: String?
    public private(set) var backgroundColor: String?
    package let foregroundColor: String?
    public private(set) var defaultReminders: [Reminder]?
    package private(set) var notificationSettings: NotificationSettings?
    public let accessRole: Role?
    public let selected: Bool?
    public let primary: Bool?
    package let hidden: Bool?
    public internal(set) var account: String?
    package let dataOwner: String?

    public init(id: String, name: String, color: String, role: Role) {
        self.id = id
        summary = name
        summaryOverride = nil
        description = nil
        timeZone = TimeZone.current.identifier
        colorId = nil
        backgroundColor = color
        foregroundColor = nil
        defaultReminders = nil
        notificationSettings = nil
        accessRole = role
        selected = true
        primary = nil
        hidden = nil
        dataOwner = nil
    }

    public var name: String { summaryOverride ?? summary }

    public var emails: Set<CalendarNotification.Kind> { Set(notificationSettings?.notifications.map(\.type) ?? []) }

    public var blocksTime: Bool {
        guard primary == true, accessRole == .owner, let domain = id.split(separator: "@").last?.lowercased(), id.contains("@") else { return false }
        return !Self.personalDomains.contains(domain)
    }

    public var writable: Bool { accessRole.map { $0 >= .writerWithoutPrivateAccess } ?? false }

    public func canEdit(_ event: Event) -> Bool {
        guard writable, event.canChange else { return false }
        return accessRole != .writerWithoutPrivateAccess || ![.private, .confidential].contains(event.visibility)
    }

    func owned(by account: String?) -> CalendarListEntry {
        var entry = self
        entry.account = account
        return entry
    }

    public var owned: Bool { accessRole == .owner }

    public func removal(for me: String?) -> CalendarRemoval? {
        if primary == true { return nil }
        guard owned else { return .unsubscribe }
        guard let dataOwner else { return id.hasSuffix("@group.calendar.google.com") ? .delete : .unsubscribe }
        return dataOwner.caseInsensitiveCompare(me ?? "") == .orderedSame ? .delete : .unsubscribe
    }

    public func applying(_ edit: CalendarEdit) -> CalendarListEntry {
        var entry = self
        if let name = edit.name {
            if owned { entry.summary = name }
            entry.summaryOverride = owned ? nil : name
        }
        if let color = edit.color {
            entry.colorId = CalendarColor.named(color)?.id
            entry.backgroundColor = color
        }
        if let reminders = edit.reminders { entry.defaultReminders = reminders }
        if let description = edit.description { entry.description = description.isEmpty ? nil : description }
        if let timeZone = edit.timeZone { entry.timeZone = timeZone.identifier }
        if let emails = edit.emails { entry.notificationSettings = NotificationSettings(notifications: CalendarNotification.sent(emails)) }
        return entry
    }
}

public enum CalendarRemoval: String, Codable, Sendable {
    case unsubscribe, delete
}

public struct CalendarEdit: Codable, Sendable {
    public var name: String?
    public var color: String?
    public var reminders: [Reminder]?
    public var description: String?
    public var timeZone: TimeZone?
    public var emails: Set<CalendarNotification.Kind>?

    public init(
        name: String? = nil, color: String? = nil, reminders: [Reminder]? = nil, description: String? = nil, timeZone: TimeZone? = nil,
        emails: Set<CalendarNotification.Kind>? = nil
    ) {
        self.name = name
        self.color = color
        self.reminders = reminders
        self.description = description
        self.timeZone = timeZone
        self.emails = emails
    }
}

public struct CalendarColor: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let hex: String

    public static let all = [
        ("Cocoa", "#ac725e"), ("Flamingo", "#d06b64"), ("Tomato", "#f83a22"), ("Tangerine", "#fa573c"), ("Pumpkin", "#ff7537"), ("Mango", "#ffad46"),
        ("Eucalyptus", "#42d692"), ("Basil", "#16a765"), ("Pistachio", "#7bd148"), ("Avocado", "#b3dc6c"), ("Citron", "#fbe983"), ("Banana", "#fad165"),
        ("Sage", "#92e1c0"), ("Peacock", "#9fe1e7"), ("Cobalt", "#9fc6e7"), ("Blueberry", "#4986e7"), ("Lavender", "#9a9cff"), ("Wisteria", "#b99aff"),
        ("Graphite", "#c2c2c2"), ("Birch", "#cabdbf"), ("Radicchio", "#cca6ac"), ("Cherry blossom", "#f691b2"), ("Grape", "#cd74e6"), ("Amethyst", "#a47ae2"),
    ].enumerated().map { CalendarColor(id: "\($0 + 1)", name: $1.0, hex: $1.1) }

    public static let usual = all[15]

    public static func named(_ hex: String?) -> CalendarColor? {
        all.first { $0.hex.caseInsensitiveCompare(hex ?? "") == .orderedSame }
    }
}

struct CalendarLabels: Decodable {
    struct Properties: Decodable {
        let eventLabels: [Label]?
    }

    struct Label: Decodable {
        let id: String
        let backgroundColor: String
    }

    let labelProperties: Properties?

    var colors: [String: String] {
        Dictionary((labelProperties?.eventLabels ?? []).map { ($0.id, $0.backgroundColor) }) { $1 }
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

public struct AclRule: Codable, Sendable, Identifiable {
    public enum ScopeType: String, Codable, Sendable {
        case `default`, user, group, domain
    }

    public struct Scope: Codable, Hashable, Sendable {
        public let type: ScopeType
        public let value: String?

        package var ruleID: String { value.map { "\(type.rawValue):\($0)" } ?? type.rawValue }
    }

    public let id: String
    public let role: Role
    public let scope: Scope

    public init(_ scope: Scope, role: Role) {
        id = scope.ruleID
        self.role = role
        self.scope = scope
    }

    public init(email: String, role: Role) {
        self.init(Scope(type: .user, value: email.lowercased()), role: role)
    }
}

extension [AclRule] {
    public func applying(_ rule: AclRule) -> [AclRule] {
        if rule.role == .none { return filter { $0.scope != rule.scope } }
        guard let index = firstIndex(where: { $0.scope == rule.scope }) else { return self + [rule] }
        var rules = self
        rules[index] = rule
        return rules
    }
}

extension AclRule.Scope {
    public init?(argument: String) {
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
