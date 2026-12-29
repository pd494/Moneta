import Foundation

public struct Calendars: Sendable {
    let service: any CalendarService

    public func on(_ account: String?) -> Calendars { Calendars(service: service.on(account)) }

    package func list() async throws -> [CalendarListEntry] {
        try await service.list("users/me/calendarList", query: ["showHidden": "true", "maxResults": "250"], as: CalendarListEntry.self)
    }

    package func calendar(_ id: String) async throws -> CalendarListEntry {
        try await service.request("GET", "users/me/calendarList/\(segment(id))", as: CalendarListEntry.self)
    }

    package func create(name: String, description: String?, timeZone: String?) async throws -> CalendarListEntry {
        var body: [String: JSON] = ["summary": .string(name)]
        if let description { body["description"] = .string(description) }
        if let timeZone { body["timeZone"] = .string(timeZone) }
        return try await calendar(service.request("POST", "calendars", body: .object(body), as: CalendarListEntry.self).id)
    }

    public func create(name: String, color: String, timeZone: TimeZone) async throws -> CalendarListEntry {
        let created = try await create(name: name, description: nil, timeZone: timeZone.identifier)
        return (try? await edit(created.id, CalendarEdit(color: color))) ?? created
    }

    @discardableResult public func edit(_ id: String, _ edit: CalendarEdit) async throws -> CalendarListEntry {
        let color = CalendarColor.named(edit.color)
        let custom = color == nil ? edit.color : nil
        return try await self.edit(
            id, name: edit.name, description: edit.description, timeZone: edit.timeZone?.identifier, colorID: color?.id,
            backgroundColor: custom, foregroundColor: custom.map { _ in "#ffffff" }, reminders: edit.reminders, notifications: edit.emails.map { emails in CalendarNotification.Kind.allCases.filter(emails.contains) })
    }

    package func edit(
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
            listFields["notificationSettings"] = try JSON(["notifications": notifications.map { CalendarNotification(type: $0, method: "email") }])
        }
        if !calendarFields.isEmpty { try await service.request("PATCH", "calendars/\(segment(id))", body: .object(calendarFields)) }
        let query = backgroundColor != nil || foregroundColor != nil ? ["colorRgbFormat": "true"] : [:]
        return try await service.request("PATCH", "users/me/calendarList/\(segment(id))", query: query, body: .object(listFields), as: CalendarListEntry.self)
    }

    public func show(_ id: String, _ shown: Bool) async throws -> Bool {
        do {
            _ = try await edit(id, selected: shown)
            return true
        } catch let error as HTTPError where (400..<500).contains(error.status) && ![401, 408, 429].contains(error.status) {
            if rateLimitWait(error.status, error.reason, attempt: 0) != nil { throw error }
            return false
        }
    }

    public func delete(_ id: String) async throws {
        try await service.request("DELETE", "calendars/\(segment(id))")
    }

    package func clearPrimary() async throws {
        try await service.request("POST", "calendars/primary/clear")
    }

    public func subscribe(_ id: String) async throws -> CalendarListEntry {
        try await service.request("POST", "users/me/calendarList", body: ["id": .string(id)], as: CalendarListEntry.self)
    }

    public func unsubscribe(_ id: String) async throws {
        try await service.request("DELETE", "users/me/calendarList/\(segment(id))")
    }

    public func sharing(_ id: String) async throws -> [AclRule] {
        try await service.list("calendars/\(segment(id))/acl", as: AclRule.self)
    }

    public func share(_ id: String, _ rule: AclRule) async throws {
        if rule.role == .none { return try await unshare(id, from: rule.scope) }
        _ = try await share(id, with: rule.scope, as: rule.role)
    }

    package func share(_ id: String, with scope: AclRule.Scope, as role: Role) async throws -> AclRule {
        try await service.request("POST", "calendars/\(segment(id))/acl", query: ["sendNotifications": "false"], body: ["role": .string(role.rawValue), "scope": JSON(scope)], as: AclRule.self)
    }

    package func unshare(_ id: String, from scope: AclRule.Scope) async throws {
        try await service.request("DELETE", "calendars/\(segment(id))/acl/\(segment(scope.ruleID))", query: ["sendNotifications": "false"])
    }

    package func colors() async throws -> Palette {
        try await service.request("GET", "colors", as: Palette.self)
    }

    func labelColors(of id: String) async throws -> [String: String] {
        try await service.request("GET", "calendars/\(segment(id))", as: CalendarLabels.self).colors
    }

    package func timeZone() async throws -> TimeZone {
        let value = try await setting("timezone")
        guard let zone = TimeZone(identifier: value) else { throw HTTPError(502, "unknown time zone \(value)") }
        return zone
    }

    package func weekCalendar(in zone: TimeZone) async throws -> Calendar {
        let value = try await setting("weekStart")
        guard let weekStart = Int(value), (0...6).contains(weekStart) else { throw HTTPError(502, "unknown week start \(value)") }
        return .gregorian(zone, weekStart: weekStart)
    }

    func autoAddsMeet() async throws -> Bool {
        try await setting("autoAddHangouts") == "true"
    }

    func defaultEventLength() async throws -> Int {
        let value = try await setting("defaultEventLength")
        guard let minutes = Int(value) else { throw HTTPError(502, "unknown default event length \(value)") }
        return minutes
    }

    private func setting(_ id: String) async throws -> String {
        try await service.request("GET", "users/me/settings/\(id)", as: Setting.self).value
    }

    package func settings() async throws -> [Setting] {
        try await service.list("users/me/settings", as: Setting.self)
    }
}

extension Calendar {
    static func gregorian(_ zone: TimeZone, weekStart: Int) -> Calendar {
        var calendar = Calendar.gregorian(zone)
        calendar.firstWeekday = weekStart + 1
        return calendar
    }
}
