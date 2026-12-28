import Foundation

private let calendarColors = [
    ("lightBlue", "#5ca9e5"), ("lightGreen", "#87d28e"), ("lightOrange", "#f8c17c"), ("lightGray", "#a6a6a6"), ("lightYellow", "#f1e066"),
    ("lightTeal", "#4ecdc4"), ("lightPink", "#f08cb4"), ("lightBrown", "#c69b7b"), ("lightRed", "#ef7f7f"),
]
private let eventColors = [
    "#a4bdfc", "#7ae7bf", "#dbadff", "#ff887c", "#fbd75b", "#ffb878", "#46d6db", "#e1e1e1", "#5484ed", "#51b749", "#dc2127",
]
private let foreground = "#1d1d1d"
private let roles = [
    "none": Role.none, "freeBusyRead": .freeBusyReader, "limitedRead": .reader, "read": .reader, "write": .writer,
    "delegateWithoutPrivateEventAccess": .writer, "delegateWithPrivateEventAccess": .writer,
]

enum OutlookCalendar {
    static let defaultReminder = 15

    static let palette: JSON = [
        "calendar": swatches(calendarColors.map(\.1)), "event": swatches(eventColors),
    ]

    static func entry(_ calendar: JSON) -> JSON {
        let index = calendarColors.firstIndex { $0.0 == calendar["color"]?.string }
        let isDefault = calendar["isDefaultCalendar"] == .bool(true)
        let canEdit = calendar["canEdit"] != .bool(false)
        let role: Role = if !canEdit { .reader } else if isDefault || calendar["canShare"] == .bool(true) { .owner } else { .writer }
        var entry: [String: JSON] = [
            "summary": calendar["name"] ?? .string(""), "accessRole": .string(role.rawValue), "selected": .bool(true),
            "defaultReminders": .array([["method": .string("popup"), "minutes": .number(Double(defaultReminder))]]),
        ]
        entry["id"] = calendar["id"]
        entry["colorId"] = index.map { .string(String($0 + 1)) }
        entry["backgroundColor"] = (calendar["hexColor"]?.filled ?? index.map { calendarColors[$0].1 }).map(JSON.string)
        if isDefault { entry["primary"] = .bool(true) }
        return .object(entry)
    }

    static func body(_ fields: [String: JSON]) throws -> JSON {
        var body: [String: JSON] = [:]
        for (key, value) in fields where value != .null {
            switch key {
            case "summary": body["name"] = value
            case "colorId":
                guard let index = value.string.flatMap(Int.init), calendarColors.indices.contains(index - 1) else {
                    throw HTTPError(400, "Outlook has no calendar color \(value.string ?? "")", reason: "invalid", provider: "Outlook")
                }
                body["color"] = .string(calendarColors[index - 1].0)
            default: throw OutlookEventBody.unsupported("changing the calendar's \(key) is")
            }
        }
        return .object(body)
    }

    static func sharingRule(_ permission: JSON) -> JSON {
        let address = permission["emailAddress"]?["address"]?.filled
        let scope: JSON = address.map { ["type": .string("user"), "value": .string($0)] } ?? ["type": .string("default")]
        let role = permission["role"]?.string.flatMap { roles[$0] } ?? .none
        return ["id": .string(address.map { "user:" + $0 } ?? "default"), "role": .string(role.rawValue), "scope": scope]
    }

    static func permission(_ rule: JSON) throws -> JSON {
        let granted: [Role: String] = [.freeBusyReader: "freeBusyRead", .reader: "read", .writer: "write"]
        guard rule["scope"]?["type"]?.string == "user", let address = rule["scope"]?["value"],
            let role = rule["role"]?.string.flatMap(Role.init(rawValue:)).flatMap({ granted[$0] })
        else { throw OutlookEventBody.unsupported("sharing a calendar this way is") }
        return ["emailAddress": ["address": address], "role": .string(role)]
    }

    static func setting(_ id: String) throws -> JSON {
        let value = switch id {
        case "timezone": TimeZone.current.identifier
        case "weekStart": String(Calendar.current.firstWeekday - 1)
        case "autoAddHangouts": "false"
        case "defaultEventLength": "30"
        default: throw HTTPError(404, "Outlook has no setting \(id)", provider: "Outlook")
        }
        return ["id": .string(id), "value": .string(value)]
    }

    private static func swatches(_ colors: [String]) -> JSON {
        .object(Dictionary(uniqueKeysWithValues: colors.enumerated().map { index, color in
            (String(index + 1), ["background": .string(color), "foreground": .string(foreground)])
        }))
    }
}
