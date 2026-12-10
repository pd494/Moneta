import Foundation

extension Moneta {
    package func calendars() async throws -> [CalendarListEntry] {
        try await googleList("users/me/calendarList", query: ["showHidden": "true", "maxResults": "250"], as: CalendarListEntry.self)
    }

    package func calendar(_ id: String) async throws -> CalendarListEntry {
        try await google("GET", "users/me/calendarList/\(segment(id))", as: CalendarListEntry.self)
    }

    package func createCalendar(name: String, description: String?, timeZone: String?) async throws -> CalendarListEntry {
        var body: [String: JSON] = ["summary": .string(name)]
        if let description { body["description"] = .string(description) }
        if let timeZone { body["timeZone"] = .string(timeZone) }
        return try await calendar(google("POST", "calendars", body: .object(body), as: CalendarListEntry.self).id)
    }

    package func editCalendar(
        _ id: String, name: String? = nil, description: String? = nil, timeZone: String? = nil, colorID: String? = nil,
        backgroundColor: String? = nil, foregroundColor: String? = nil, hidden: Bool? = nil, selected: Bool? = nil,
        reminders: [Reminder]? = nil, notifications: [CalendarNotification.Kind]? = nil
    ) async throws -> CalendarListEntry {
        var calendarFields: [String: JSON] = [:]
        var listFields: [String: JSON] = [:]
        if let name {
            let owner = try await calendar(id).accessRole == .owner
            if owner { calendarFields["summary"] = .string(name) }
            listFields["summaryOverride"] = owner ? .null : .string(name)
        }
        if let description { calendarFields["description"] = description.isEmpty ? .null : .string(description) }
        if let timeZone { calendarFields["timeZone"] = .string(timeZone) }
        if let colorID { listFields["colorId"] = .string(colorID) }
        if let backgroundColor { listFields["backgroundColor"] = .string(backgroundColor) }
        if let foregroundColor { listFields["foregroundColor"] = .string(foregroundColor) }
        if let hidden { listFields["hidden"] = .bool(hidden) }
        if let selected { listFields["selected"] = .bool(selected) }
        if let reminders { listFields["defaultReminders"] = try JSON(reminders) }
        if let notifications {
            let items = notifications.map { CalendarNotification(type: $0, method: "email") }
            listFields["notificationSettings"] = try JSON(["notifications": items])
        }
        if !listFields.isEmpty {
            let rgb = backgroundColor != nil || foregroundColor != nil
            let entry = try await google(
                "PATCH", "users/me/calendarList/\(segment(id))", query: rgb ? ["colorRgbFormat": "true"] : [:], body: .object(listFields),
                as: CalendarListEntry.self)
            if calendarFields.isEmpty { return entry }
        }
        if !calendarFields.isEmpty {
            try await google("PATCH", "calendars/\(segment(id))", body: .object(calendarFields))
        }
        return try await calendar(id)
    }

    package func deleteCalendar(_ id: String) async throws {
        try await google("DELETE", "calendars/\(segment(id))")
    }

    package func clearPrimary() async throws {
        try await google("POST", "calendars/primary/clear")
    }

    package func subscribe(_ id: String) async throws -> CalendarListEntry {
        try await google("POST", "users/me/calendarList", body: ["id": .string(id)], as: CalendarListEntry.self)
    }

    package func unsubscribe(_ id: String) async throws {
        try await google("DELETE", "users/me/calendarList/\(segment(id))")
    }

    package func sharing(_ id: String) async throws -> [AclRule] {
        try await googleList("calendars/\(segment(id))/acl", as: AclRule.self)
    }

    package func share(_ id: String, with scope: AclRule.Scope, as role: Role) async throws -> AclRule {
        let body: JSON = ["role": .string(role.rawValue), "scope": try JSON(scope)]
        return try await google("POST", "calendars/\(segment(id))/acl", query: ["sendNotifications": "false"], body: body, as: AclRule.self)
    }

    package func unshare(_ id: String, from scope: AclRule.Scope) async throws {
        try await google("DELETE", "calendars/\(segment(id))/acl/\(segment(scope.ruleID))", query: ["sendNotifications": "false"])
    }

    package func colors() async throws -> Palette {
        try await google("GET", "colors", as: Palette.self)
    }

    package func timeZone(_ chosen: TimeZone? = nil) async throws -> TimeZone {
        if let chosen { return chosen }
        let setting = try await google("GET", "users/me/settings/timezone", as: Setting.self)
        guard let zone = TimeZone(identifier: setting.value) else { throw HTTPError(200, "unknown time zone \(setting.value)") }
        return zone
    }

    package func settings() async throws -> [Setting] {
        try await googleList("users/me/settings", as: Setting.self)
    }
}
