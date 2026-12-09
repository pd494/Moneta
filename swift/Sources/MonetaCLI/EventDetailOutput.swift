import ArgumentParser
import Foundation
import MonetaCore

extension Output {
    func detailLines(_ event: Event) -> [String] {
        let guests = event.attendees.map { guest in
            let flags = [guest.isOrganizer ? "organizer" : nil, guest.isOptional ? "optional" : nil, guest.isSelf ? "you" : nil]
            return ([guest.email.rawValue, guest.response.answer.rawValue] + flags.compactMap { $0 }).joined(separator: " ")
        }
        let permissions = event.guestPermissions
        let rows: [(String, String?)] = [
            ("location", event.location),
            ("notes", event.notes),
            ("kind", kindText(event.kind)),
            ("guests", guests.isEmpty ? nil : guests.joined(separator: "; ")),
            ("guests can", "modify \(yesNo(permissions.canModify)), invite \(yesNo(permissions.canInviteOthers)), see list \(yesNo(permissions.canSeeGuestList))"),
            ("reminders", remindersText(event.reminders)),
            ("visibility", event.visibility == .calendarDefault ? "default" : event.visibility.rawValue),
            ("availability", event.availability.rawValue),
            ("conference", event.conference.map(conferenceText)),
            ("color", appearanceText(event.appearance)),
            ("attachments", event.attachments.items.isEmpty ? nil : event.attachments.items.map(\.url.absoluteString).joined(separator: " ")),
        ]
        return rows.compactMap { name, value in value.map { name.padding(toLength: 14, withPad: " ", startingAt: 0) + $0 } }
    }

    func join(_ conference: Conference?) throws {
        switch conference {
        case .ready(_, let url, let entryPoints, _):
            if json { return emit(JoinJSON(url: url.absoluteString, entryPoints: entryPoints.map(EntryPointJSON.init))) }
            print(([url.absoluteString] + entryPoints.filter { $0.kind == .phone }.map(dialIn)).joined(separator: "\n"))
        case .link(let url):
            if json { return emit(JoinJSON(url: url.absoluteString, entryPoints: [])) }
            print(url.absoluteString)
        case .requested: throw ValidationError("The conference link is not ready yet. Run moneta sync.")
        case .failed: throw ValidationError("The provider could not create the conference.")
        case nil: throw ValidationError("This event has no conference.")
        }
    }

    private func dialIn(_ entry: EntryPoint) -> String {
        "dial-in  \(entry.label ?? entry.uri.absoluteString)" + (entry.pin.map { "  pin \($0)" } ?? "")
    }

    private func yesNo(_ value: Bool) -> String { value ? "yes" : "no" }

    private func remindersText(_ reminders: Reminders) -> String {
        switch reminders {
        case .calendarDefault: "calendar default"
        case .custom(let set): set.items.isEmpty ? "none" : set.items.map { "\(minutesText($0.minutesBefore)) \($0.method.rawValue)" }.joined(separator: ", ")
        }
    }

    private func minutesText(_ minutes: Int) -> String {
        if minutes > 0, minutes % 1440 == 0 { return "\(minutes / 1440)d" }
        if minutes > 0, minutes % 60 == 0 { return "\(minutes / 60)h" }
        return "\(minutes)m"
    }

    private func conferenceText(_ conference: Conference) -> String {
        switch conference {
        case .requested: "requested"
        case .ready(_, let url, _, _): url.absoluteString
        case .failed: "failed"
        case .link(let url): url.absoluteString
        }
    }

    private func appearanceText(_ appearance: Appearance) -> String? {
        switch appearance {
        case .calendarDefault: nil
        case .palette(let key): key.name ?? key.rawValue
        case .label(let label): "label \(label)"
        }
    }

    private func kindText(_ kind: EventKind) -> String? {
        switch kind {
        case .standard: nil
        case .focusTime(let focus):
            "focus time, do not disturb \(yesNo(focus.doNotDisturb)), decline \(focus.autoDecline.rawValue)" + messageText(focus.declineMessage)
        case .outOfOffice(let office): "out of office, decline \(office.autoDecline.rawValue)" + messageText(office.declineMessage)
        case .workingLocation(let location): "working location, \(locationText(location))"
        case .birthday(let birthday): birthday.kind.rawValue
        case .fromGmail: "from Gmail"
        }
    }

    private func messageText(_ message: String?) -> String { message.map { ", message \"\($0)\"" } ?? "" }

    private func locationText(_ location: WorkingLocation) -> String {
        switch location {
        case .home: "home"
        case .office(let label, _, _, _, _): "office" + (label.map { " \($0)" } ?? "")
        case .custom(let label): "custom" + (label.map { " \($0)" } ?? "")
        }
    }
}

private struct JoinJSON: Encodable {
    let url: String
    let entryPoints: [EntryPointJSON]
}

private struct EntryPointJSON: Encodable {
    let kind: String
    let uri: String
    let label: String?
    let pin: String?

    init(_ entry: EntryPoint) {
        (kind, uri, label, pin) = (entry.kind.rawValue, entry.uri.absoluteString, entry.label, entry.pin)
    }
}

struct EventDetailJSON: Encodable {
    private enum Keys: String, CodingKey {
        case guests, reminders, visibility, availability, conference, color, attachments, kind
    }

    private struct GuestJSON: Encodable {
        let email: String
        let response: String
        let optional: Bool
        let organizer: Bool
        let you: Bool
    }

    private let base: EventJSON
    private let event: Event

    init(_ occurrence: Occurrence) {
        base = EventJSON(occurrence)
        event = occurrence.event
    }

    func encode(to encoder: any Encoder) throws {
        try base.encode(to: encoder)
        var container = encoder.container(keyedBy: Keys.self)
        let guests = event.attendees.map {
            GuestJSON(email: $0.email.rawValue, response: $0.response.answer.rawValue, optional: $0.isOptional, organizer: $0.isOrganizer, you: $0.isSelf)
        }
        try container.encode(guests, forKey: .guests)
        try container.encode(event.visibility.rawValue, forKey: .visibility)
        try container.encode(event.availability.rawValue, forKey: .availability)
        try container.encode(event.kind.name.rawValue, forKey: .kind)
        try container.encode(event.attachments.items.map(\.url.absoluteString), forKey: .attachments)
        if case .custom(let set) = event.reminders {
            try container.encode(set.items.map { "\($0.method.rawValue):\($0.minutesBefore)" }, forKey: .reminders)
        }
        if case .ready(_, let url, _, _) = event.conference ?? .failed(.addOn) {
            try container.encode(url.absoluteString, forKey: .conference)
        }
        if case .palette(let key) = event.appearance { try container.encode(key.name ?? key.rawValue, forKey: .color) }
    }
}
