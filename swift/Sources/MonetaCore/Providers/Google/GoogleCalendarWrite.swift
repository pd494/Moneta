import Foundation

enum GoogleCalendarWrite {
    static let personalQuery = [URLQueryItem(name: "colorRgbFormat", value: "true")]

    static func create(_ draft: CalendarDraft) -> Data {
        var object: [String: Any] = ["summary": draft.name, "timeZone": draft.timeZone.identifier]
        object["description"] = draft.notes
        object["location"] = draft.location
        return body(object)
    }

    static func shared(_ patch: CalendarPatch) -> Data? {
        body(for: patch, shared: true)
    }

    static func personal(_ patch: CalendarPatch) -> Data? {
        body(for: patch, shared: false)
    }

    static func subscribe(_ id: CalendarID) -> Data {
        body(["id": id.remote])
    }

    private static func body(for patch: CalendarPatch, shared: Bool) -> Data? {
        let fields = patch.fields.filter { $0.isShared == shared }
        guard !fields.isEmpty else { return nil }
        var object: [String: Any] = [:]
        for field in fields { field.write(patch.values, into: &object) }
        return body(object)
    }

    private static func body(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}

private extension CalendarField {
    func write(_ calendar: CalendarEntry, into object: inout [String: Any]) {
        switch self {
        case .name: object["summary"] = calendar.name
        case .notes: object["description"] = calendar.notes ?? NSNull()
        case .location: object["location"] = calendar.location ?? NSNull()
        case .timeZone: object["timeZone"] = calendar.timeZone.identifier
        case .color: object["backgroundColor"] = calendar.color?.rawValue
        case .isHidden: object["hidden"] = calendar.isHidden
        case .isSelected: object["selected"] = calendar.isSelected
        case .defaultReminders:
            object["defaultReminders"] = calendar.defaultReminders.map { ["method": $0.method.rawValue, "minutes": $0.minutesBefore] }
        case .notifications:
            object["notificationSettings"] = ["notifications": calendar.notifications.map(\.rawValue).sorted().map { ["type": $0, "method": "email"] }]
        }
    }
}
