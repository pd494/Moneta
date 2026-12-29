import Foundation

public struct Event: Codable, Sendable, Identifiable {
    public enum Time: Codable, Sendable {
        case day(DateComponents)
        case moment(Date, zone: String?)

        private enum Keys: String, CodingKey {
            case date, dateTime, timeZone
        }

        public init(from decoder: any Decoder) throws {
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

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            switch self {
            case .day(let day):
                try container.encode(day.text, forKey: .date)
            case .moment(let date, let zone):
                try container.encode(date, forKey: .dateTime)
                try container.encodeIfPresent(zone, forKey: .timeZone)
            }
        }

        public var isDay: Bool {
            if case .day = self { true } else { false }
        }

        public var zone: TimeZone? {
            if case .moment(_, let identifier?) = self { TimeZone(identifier: identifier) } else { nil }
        }

        public func instant(in zone: TimeZone) -> Date {
            switch self {
            case .day(let day): Calendar.gregorian(zone).date(from: day)!
            case .moment(let date, _): date
            }
        }
    }

    public enum Response: String, Codable, Sendable, CaseIterable {
        case needsAction, accepted, declined, tentative
    }

    public enum Visibility: String, Codable, Sendable {
        case `default`, `public`, `private`, confidential
    }

    public enum Availability: String, Codable, Sendable, CaseIterable {
        case busy = "opaque"
        case free = "transparent"
    }

    public enum Kind: String, Codable, Sendable {
        case `default`, birthday, focusTime, fromGmail, outOfOffice, workingLocation
    }

    public enum AutoDecline: String, Codable, Sendable {
        case declineNone, declineAllConflictingInvitations, declineOnlyNewConflictingInvitations
    }

    package enum ChatStatus: String, Codable {
        case available, doNotDisturb
    }

    public struct Attendee: Codable, Sendable {
        private enum CodingKeys: String, CodingKey {
            case email, displayName, responseStatus, optional, organizer, comment, additionalGuests, resource
            case me = "self"
        }

        public let email: String
        public var displayName: String?
        public var responseStatus: Response?
        public var optional: Bool?
        public var organizer: Bool?
        public internal(set) var comment: String?
        package var additionalGuests: Int?
        package var resource: Bool?
        public var me: Bool?

        func has(_ address: String) -> Bool { email.caseInsensitiveCompare(address) == .orderedSame }
    }

    public struct Attachment: Codable, Sendable {
        public let fileUrl: String
        public var title: String?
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

    public struct Reminders: Codable, Sendable {
        public var useDefault: Bool
        public var overrides: [Reminder]?

        public init(useDefault: Bool, overrides: [Reminder]? = nil) {
            self.useDefault = useDefault
            self.overrides = overrides
        }
    }

    package enum WorkingPlace: String, Codable, CaseIterable {
        case homeOffice, officeLocation, customLocation
    }

    public internal(set) var id: String
    public internal(set) var status: String?
    public let summary: String?
    public let description: String?
    public let location: String?
    public internal(set) var start: Time
    public internal(set) var end: Time
    public internal(set) var recurrence: [String]?
    public internal(set) var recurringEventId: String?
    public internal(set) var originalStartTime: Time?
    package let iCalUID: String?
    public let htmlLink: String?
    public let organizer: Attendee?
    public internal(set) var attendees: [Attendee]?
    public let guestsCanModify: Bool?
    public let guestsCanInviteOthers: Bool?
    public let guestsCanSeeOtherGuests: Bool?
    package let hangoutLink: String?
    package let conferenceData: Conference?
    public let attachments: [Attachment]?
    public let reminders: Reminders?
    public let colorId: String?
    public internal(set) var eventLabelId: String?
    public let visibility: Visibility?
    public let transparency: Availability?
    public let eventType: Kind?
    package let focusTimeProperties: JSON?
    package let outOfOfficeProperties: JSON?
    package let workingLocationProperties: JSON?
    package let extendedProperties: [String: [String: String]]?
    public var calendar: String?
    public internal(set) var account: String?
    public internal(set) var color: String?

    init(_ raw: [String: JSON]) throws {
        try self.init(stored: Self.stored(raw))
    }

    init(stored data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self = try decoder.decode(Event.self, from: data)
    }

    static func stored(_ raw: [String: JSON]) throws -> Data {
        var item = raw
        if item["status"]?.string == "cancelled", let slot = item["originalStartTime"] {
            item["start"] = item["start"] ?? slot
            item["end"] = item["end"] ?? slot
        }
        return try JSONEncoder().encode(item)
    }

    public var videoLink: String? {
        hangoutLink ?? conferenceData?.entryPoints?.first { $0.entryPointType == "video" }?.uri
    }

    public var files: [Attachment] { (attachments ?? []).filter { URL(string: $0.fileUrl)?.scheme == "https" } }

    public var placeName: String? {
        let name = location?.split(whereSeparator: { $0 == "," || $0.isNewline }).first?.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty || name.contains("://") ? nil : name
    }

    public var callLink: URL? {
        if let videoLink { return URL(string: videoLink).flatMap { $0.scheme == "https" ? $0 : nil } }
        return [location ?? "", notes].lazy.compactMap(Self.callLink).first
    }

    private static func callLink(in text: String) -> URL? {
        text.matches(of: /https:\/\/[^\s<>"')\]]+/).lazy.compactMap { URL(string: String($0.output).trimmingCharacters(in: .punctuationCharacters.subtracting(["/"]))) }.first { url in
            guard let host = url.host()?.lowercased(), url.path().count > 1 else { return false }
            return callHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }

    private static let callHosts = ["zoom.us", "zoomgov.com", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "facetime.apple.com",
                                    "whereby.com", "gotomeeting.com", "chime.aws", "meet.jit.si", "around.co"]

    public var canChange: Bool {
        attendees?.isEmpty != false || organizer?.me == true || guestsCanModify == true
    }

    public var notes: String {
        guard let description else { return "" }
        var text = description
        if text.contains("<") {
            text = text
                .replacing(/<a\s[^>]*?href\s*=\s*["']([^"']*)["'][^>]*>(.*?)<\/a>/.ignoresCase().dotMatchesNewlines()) { link in
                    let address = String(link.1), name = link.2.replacing(/<[^>]*>/, with: "")
                    let same = name.isEmpty || address.replacing(/^(mailto:|https?:\/\/)|\/$/, with: "") == name.replacing(/^https?:\/\/|\/$/, with: "")
                    return same ? String(name.isEmpty ? address[...] : name[...]) : "\(name) (\(address))"
                }
                .replacing(/<br\s*\/?>|<\/(p|li|div|h[1-6])>/.ignoresCase(), with: "\n")
                .replacing(/<\/?(p|li|div|h[1-6]|a|b|i|u|s|em|strong|strike|span|font|ul|ol|table|tbody|tr|td|th|hr|pre|code|blockquote|sub|sup|small|img|html-blob)(\s[^>]*)?\/?>/.ignoresCase(), with: "")
        }
        if text.contains("&") {
            text = text.replacing("&nbsp;", with: " ").replacing("&lt;", with: "<").replacing("&gt;", with: ">")
                .replacing("&quot;", with: "\"").replacing("&#39;", with: "'").replacing("&amp;", with: "&")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var myAnswer: Response? {
        attendees?.first { $0.me == true }.map { $0.responseStatus ?? .needsAction }
    }

    public var myNote: String { attendees?.first { $0.me == true }?.comment ?? "" }

    public var invited: Bool { myAnswer != nil && organizer?.me != true }

    public var declined: Bool { myAnswer == .declined }

    func colored(byCalendar color: String?) -> Event {
        guard colorId == nil, eventLabelId == nil else { return self }
        var event = self
        event.color = color
        return event
    }

    func answered(_ response: Response, comment: String?) -> Event {
        var event = self
        guard let mine = attendees?.firstIndex(where: { $0.me == true }) else { return event }
        event.attendees?[mine].responseStatus = response
        if let comment { event.attendees?[mine].comment = comment }
        return event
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
