import Foundation

package struct Event: Codable {
    package enum Time: Codable {
        case day(DateComponents)
        case moment(Date, zone: String?)

        private enum Keys: String, CodingKey {
            case date, dateTime, timeZone
        }

        package init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            if let text = try container.decodeIfPresent(String.self, forKey: .date) {
                let parts = text.split(separator: "-").compactMap { Int($0) }
                guard parts.count == 3 else {
                    throw DecodingError.dataCorruptedError(forKey: .date, in: container, debugDescription: text)
                }
                self = .day(DateComponents(year: parts[0], month: parts[1], day: parts[2]))
            } else {
                self = .moment(
                    try container.decode(Date.self, forKey: .dateTime), zone: try container.decodeIfPresent(String.self, forKey: .timeZone))
            }
        }

        package func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            switch self {
            case .day(let day):
                try container.encode(day.text, forKey: .date)
            case .moment(let date, let zone):
                try container.encode(date, forKey: .dateTime)
                try container.encodeIfPresent(zone, forKey: .timeZone)
            }
        }

        package var isDay: Bool {
            if case .day = self { true } else { false }
        }

        package var zone: TimeZone? {
            if case .moment(_, let identifier?) = self { TimeZone(identifier: identifier) } else { nil }
        }

        package func instant(in zone: TimeZone) -> Date {
            switch self {
            case .day(let day): Calendar.gregorian(zone).date(from: day)!
            case .moment(let date, _): date
            }
        }
    }

    package enum Response: String, Codable, CaseIterable {
        case needsAction, accepted, declined, tentative
    }

    package enum Visibility: String, Codable {
        case `default`, `public`, `private`, confidential
    }

    package enum Availability: String, Codable, CaseIterable {
        case busy = "opaque"
        case free = "transparent"
    }

    package enum Kind: String, Codable {
        case `default`, birthday, focusTime, fromGmail, outOfOffice, workingLocation
    }

    package enum AutoDecline: String, Codable {
        case declineNone, declineAllConflictingInvitations, declineOnlyNewConflictingInvitations
    }

    package enum ChatStatus: String, Codable {
        case available, doNotDisturb
    }

    package struct Attendee: Codable {
        private enum CodingKeys: String, CodingKey {
            case email, displayName, responseStatus, optional, organizer, comment, additionalGuests, resource
            case me = "self"
        }

        package let email: String
        package var displayName: String?
        package var responseStatus: Response?
        package var optional: Bool?
        package var organizer: Bool?
        package var comment: String?
        package var additionalGuests: Int?
        package var resource: Bool?
        package var me: Bool?

        func has(_ address: String) -> Bool { email.caseInsensitiveCompare(address) == .orderedSame }
    }

    package struct Attachment: Codable {
        package let fileUrl: String
        package var title: String?
        package var mimeType: String?
        package var iconLink: String?
        package var fileId: String?
    }

    package struct Conference: Codable {
        package struct EntryPoint: Codable {
            package let entryPointType: String
            package let uri: String?
        }

        package let entryPoints: [EntryPoint]?
    }

    package struct Reminders: Codable {
        package var useDefault: Bool
        package var overrides: [Reminder]?

        package init(useDefault: Bool, overrides: [Reminder]? = nil) {
            self.useDefault = useDefault
            self.overrides = overrides
        }
    }

    package enum WorkingPlace: String, Codable, CaseIterable {
        case homeOffice, officeLocation, customLocation
    }

    package let id: String
    package let status: String?
    package let summary: String?
    package let description: String?
    package let location: String?
    package internal(set) var start: Time
    package internal(set) var end: Time
    package internal(set) var recurrence: [String]?
    package let recurringEventId: String?
    package let originalStartTime: Time?
    package let iCalUID: String?
    package let htmlLink: String?
    package let organizer: Attendee?
    package let attendees: [Attendee]?
    package let guestsCanModify: Bool?
    package let guestsCanInviteOthers: Bool?
    package let guestsCanSeeOtherGuests: Bool?
    package let hangoutLink: String?
    package let conferenceData: Conference?
    package let attachments: [Attachment]?
    package let reminders: Reminders?
    package let colorId: String?
    package let visibility: Visibility?
    package let transparency: Availability?
    package let eventType: Kind?
    package let focusTimeProperties: JSON?
    package let outOfOfficeProperties: JSON?
    package let workingLocationProperties: JSON?
    package let extendedProperties: [String: [String: String]]?
    package var calendar: String?

    package var videoLink: String? {
        hangoutLink ?? conferenceData?.entryPoints?.first { $0.entryPointType == "video" }?.uri
    }

    package var declined: Bool {
        attendees?.contains { $0.me == true && $0.responseStatus == .declined } == true
    }

    package func matches(who: String? = nil, place: String? = nil, without: String? = nil) -> Bool {
        if let who, !who.isEmpty {
            var names = [organizer?.email, organizer?.displayName]
            for guest in attendees ?? [] { names += [guest.email, guest.displayName] }
            if !names.contains(where: { contains($0, who) }) { return false }
        }
        if let place, !place.isEmpty, !contains(location, place) { return false }
        if let without, !without.isEmpty, [summary, description, location].contains(where: { contains($0, without) }) { return false }
        return true
    }
}

private func contains(_ text: String?, _ part: String) -> Bool {
    text?.range(of: part, options: [.caseInsensitive, .diacriticInsensitive]) != nil
}

extension DateComponents {
    package var text: String { String(format: "%04d-%02d-%02d", year!, month!, day!) }
}

extension Calendar {
    func days(from start: Date, to end: Date) -> Int {
        dateComponents([.day], from: startOfDay(for: start), to: startOfDay(for: end)).day!
    }
}
