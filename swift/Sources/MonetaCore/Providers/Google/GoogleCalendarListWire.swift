import Foundation

struct GoogleCalendarListPage {
    let calendars: [CalendarEntry]
    let nextPageToken: String?

    init(json: Data, account: AccountID) throws(ProviderError) {
        let wire = try GoogleJSON.decode(ListWire.self, from: json)
        calendars = (wire.items ?? []).compactMap { $0.entry(in: account) }
        nextPageToken = wire.nextPageToken
    }
}

private struct ListWire: Decodable {
    let items: [EntryWire]?
    let nextPageToken: String?
}

private struct EntryWire: Decodable {
    struct DefaultReminder: Decodable {
        let method: Reminder.Method
        let minutes: Int
    }
    struct NotificationSettings: Decodable {
        struct Notification: Decodable { let type: String }
        let notifications: [Notification]
    }

    let id: String
    let summary: String?
    let summaryOverride: String?
    let description: String?
    let location: String?
    let timeZone: String?
    let primary: Bool?
    let accessRole: String
    let backgroundColor: String?
    let hidden: Bool?
    let selected: Bool?
    let defaultReminders: [DefaultReminder]?
    let notificationSettings: NotificationSettings?

    func entry(in account: AccountID) -> CalendarEntry? {
        let access: AccessRole? = switch accessRole {
        case "owner": .owner
        case "writer", "writerWithoutPrivateAccess": .writer
        case "reader": .reader
        case "freeBusyReader": .freeBusyReader
        default: nil
        }
        guard let access else { return nil }
        return CalendarEntry(
            id: CalendarID(account: account, remote: id),
            name: summaryOverride ?? summary ?? id,
            timeZone: timeZone.flatMap(TimeZone.init(identifier:)) ?? .gmt,
            access: access,
            isPrimary: primary ?? false,
            notes: description,
            location: location,
            color: backgroundColor.flatMap(CalendarColor.init),
            isHidden: hidden ?? false,
            isSelected: selected ?? false,
            defaultReminders: (defaultReminders ?? []).compactMap { try? Reminder($0.method, minutesBefore: $0.minutes) },
            notifications: Set((notificationSettings?.notifications ?? []).compactMap { CalendarNotice(rawValue: $0.type) })
        )
    }
}
