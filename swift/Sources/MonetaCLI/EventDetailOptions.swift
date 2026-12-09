import ArgumentParser
import Foundation
import MonetaCore

protocol EventDetailFields {
    var kind: EventKind { get set }
    var attendees: [Attendee] { get set }
    var guestPermissions: GuestPermissions { get set }
    var reminders: Reminders { get set }
    var conference: Conference? { get set }
    var appearance: Appearance { get set }
    var visibility: Visibility { get set }
    var availability: Availability { get set }
    var attachments: AttachmentList { get set }
}

extension Event: EventDetailFields {}
extension EventDraft: EventDetailFields {}
extension EmailAddress: ExpressibleByArgument {}

enum VisibilityChoice: String, ExpressibleByArgument, CaseIterable {
    case `default`, `public`, `private`

    var visibility: Visibility {
        switch self {
        case .default: .calendarDefault
        case .public: .public
        case .private: .private
        }
    }
}

enum AvailabilityChoice: EnumerableFlag {
    case busy, free

    var availability: Availability { self == .busy ? .busy : .free }
}

struct EventDetailOptions: ParsableArguments {
    @Option(name: .customLong("guest"), help: "Invite a guest. Repeatable.") var guests: [EmailAddress] = []
    @Option(name: .customLong("optional-guest"), help: "Invite an optional guest. Repeatable.") var optionalGuests: [EmailAddress] = []
    @Flag(inversion: .prefixedNo) var guestsCanModify: Bool?
    @Flag(inversion: .prefixedNo) var guestsCanInvite: Bool?
    @Flag(inversion: .prefixedNo) var guestsCanSeeGuests: Bool?
    @Option(name: .customLong("reminder"), help: "[popup:|email:]10m, 1h or 1d. Repeatable, at most 5.") var reminders: [String] = []
    @Flag(help: "Remove every reminder.") var noReminders = false
    @Flag(help: "Use the calendar's default reminders.") var defaultReminders = false
    @Option var visibility: VisibilityChoice?
    @Flag var availability: AvailabilityChoice?
    @Flag(help: "Request a Google Meet link.") var meet = false
    @Option(help: "Palette color: \(ColorKey.paletteNames.joined(separator: ", ")).") var color: String?
    @Option(name: .customLong("attach"), help: "Attach a file by URL. Repeatable, at most 25.") var attachments: [String] = []
    @OptionGroup var kindOptions: EventKindOptions

    func validate() throws {
        guard [noReminders, defaultReminders, !reminders.isEmpty].filter({ $0 }).count <= 1 else {
            throw ValidationError("Give only one of --reminder, --no-reminders or --default-reminders.")
        }
    }

    func resolve(against event: Event? = nil, removingGuests removed: [EmailAddress] = []) throws -> EventDetails {
        var details = EventDetails()
        details.attendees = guestList(from: event?.attendees ?? [], removing: removed)
        details.guestPermissions = permissions(from: event?.guestPermissions ?? GuestPermissions())
        details.reminders = try parsedReminders()
        details.visibility = visibility?.visibility
        details.availability = availability?.availability
        details.conference = meet && event?.conference == nil ? .requested(.googleMeet) : nil
        details.appearance = try color.map(parsedColor)
        details.attachments = try parsedAttachments(appending: event?.attachments.items ?? [])
        details.kind = try kindOptions.resolve(current: event?.kind ?? .standard)
        return details
    }

    private func guestList(from current: [Attendee], removing removed: [EmailAddress]) -> [Attendee]? {
        guard !guests.isEmpty || !optionalGuests.isEmpty || !removed.isEmpty else { return nil }
        var list = current.filter { !removed.contains($0.email) }
        for (email, isOptional) in guests.map({ ($0, false) }) + optionalGuests.map({ ($0, true) }) {
            if let index = list.firstIndex(where: { $0.email == email }) {
                list[index].isOptional = isOptional
            } else {
                list.append(Attendee(email: email, isOptional: isOptional))
            }
        }
        return list
    }

    private func permissions(from current: GuestPermissions) -> GuestPermissions? {
        guard guestsCanModify != nil || guestsCanInvite != nil || guestsCanSeeGuests != nil else { return nil }
        var permissions = current
        permissions.canModify = guestsCanModify ?? permissions.canModify
        permissions.canInviteOthers = guestsCanInvite ?? permissions.canInviteOthers
        permissions.canSeeGuestList = guestsCanSeeGuests ?? permissions.canSeeGuestList
        return permissions
    }

    private func parsedReminders() throws -> Reminders? {
        if defaultReminders { return .calendarDefault }
        if noReminders { return .custom(try ReminderSet([])) }
        return try reminders.isEmpty ? nil : .custom(ReminderSet(reminders.map(Self.reminder)))
    }

    private static func reminder(_ text: String) throws -> Reminder {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        let (prefix, length) = parts.count == 2 ? (parts[0], parts[1]) : ("popup", text)
        guard let method = Reminder.Method(rawValue: prefix) else {
            throw ValidationError("\(prefix) is not a reminder method. Use popup or email.")
        }
        let minutes = length == "0" ? 0 : Int(try Length.seconds(length) / 60)
        return try Reminder(method, minutesBefore: minutes)
    }

    private func parsedColor(_ text: String) throws -> Appearance {
        guard let key = ColorKey(name: text) ?? Int(text).flatMap({ (1...11).contains($0) ? ColorKey(text) : nil }) else {
            throw ValidationError("\(text) is not a color. Use \(ColorKey.paletteNames.joined(separator: ", ")) or 1-11.")
        }
        return .palette(key)
    }

    private func parsedAttachments(appending current: [Attachment]) throws -> AttachmentList? {
        guard !attachments.isEmpty else { return nil }
        let added = try attachments.map { text -> Attachment in
            guard let url = URL(string: text), url.scheme != nil else { throw ValidationError("\(text) is not a URL.") }
            return Attachment(url: url)
        }
        return try AttachmentList(current + added)
    }
}

struct EventDetails: Sendable {
    var attendees: [Attendee]?
    var guestPermissions: GuestPermissions?
    var reminders: Reminders?
    var visibility: Visibility?
    var availability: Availability?
    var conference: Conference?
    var appearance: Appearance?
    var attachments: AttachmentList?
    var kind: EventKind?

    func apply(to target: inout some EventDetailFields) {
        target.attendees = attendees ?? target.attendees
        target.guestPermissions = guestPermissions ?? target.guestPermissions
        target.reminders = reminders ?? target.reminders
        target.visibility = visibility ?? target.visibility
        target.availability = availability ?? target.availability
        target.conference = conference ?? target.conference
        target.appearance = appearance ?? target.appearance
        target.attachments = attachments ?? target.attachments
        target.kind = kind ?? target.kind
    }
}
