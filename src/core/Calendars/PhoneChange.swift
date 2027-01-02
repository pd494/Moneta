import Foundation

struct PhoneEventID {
    let item: String
    let slot: Date?

    static func text(_ item: String, slot: Date, allDay: Bool, zone: TimeZone) -> String {
        item + "_" + Placement(start: slot, zone: zone, allDay: allDay).compact(slot)
    }

    init(_ text: String, zone: TimeZone) {
        let parts = text.wholeMatch(of: /(.+)_(\d{8}(?:T\d{6}Z)?)/)
        item = parts.map { String($0.1) } ?? text
        slot = parts.flatMap { RepeatRules.dateLines("EXDATE", in: ["EXDATE:\($0.2)"], zone: zone).first }
    }
}

public struct PhoneChange: Sendable {
    public enum Target: Equatable, Sendable {
        case new(String), item(String), occurrence(String, Date)
    }

    public struct Times: Equatable, Sendable {
        public let start: Date
        public let end: Date
        public let allDay: Bool
        public let zone: TimeZone?
    }

    public let target: Target
    public private(set) var onlyThis = false
    public private(set) var deletes = false
    public private(set) var following: String?
    public private(set) var calendar: String?
    public private(set) var title: String?
    public private(set) var place: String?
    public private(set) var notes: String?
    public private(set) var times: Times?
    public private(set) var rules: [String]?
    public private(set) var skipped: [Date] = []
    public private(set) var free: Bool?
    public private(set) var alerts: [Int]?

    public init(_ write: EventWrite, zone: TimeZone = .current) throws {
        switch write.call {
        case .create(let edit, let calendar):
            guard let event = write.change.added.first else { throw HTTPError(400, "a new event is missing") }
            target = .new(event.id)
            fill(from: edit.creating, event, replacing: nil, zone: zone)
            self.calendar = PhoneCalendars.identifier(of: calendar)
        case .edit(let id, _, let scope, let edit):
            let place = PhoneEventID(id, zone: zone)
            let tail = scope == .following ? write.change.added.first { $0.id == edit.id } : nil
            guard let event = tail ?? write.change.added.first(where: { $0.id == (scope == .this ? id : place.item) }) else { throw HTTPError(400, "the changed event is missing") }
            onlyThis = scope == .this
            target = (onlyThis || tail != nil) ? place.target : .item(place.item)
            following = tail?.id
            fill(from: edit, event, replacing: write.change.removed.first { $0.id == place.item }, zone: zone)
        case .delete(let id, _, let scope, _):
            let place = PhoneEventID(id, zone: zone)
            target = scope == .all ? .item(place.item) : place.target
            onlyThis = scope == .this
            deletes = true
        case .respond:
            throw HTTPError(400, "Apple calendars take no answers")
        }
    }

    private mutating func fill(from edit: EventEdit, _ event: Event, replacing old: Event?, zone: TimeZone) {
        (title, place, notes) = (edit.title, edit.location, edit.description)
        calendar = edit.calendar.map(PhoneCalendars.identifier)
        free = edit.availability.map { $0 == .free }
        alerts = edit.reminders.map { ($0.overrides ?? []).map(\.minutes) }
        guard edit.movesTime || edit.repeats else { return }
        times = Times(start: event.start.instant(in: zone), end: event.end.instant(in: zone), allDay: event.start.isDay, zone: event.start.zone)
        guard edit.repeats || !onlyThis else { return }
        let start = event.start.instant(in: zone), local = event.start.zone ?? zone
        skipped = RepeatRules.dateLines("EXDATE", in: event.recurrence ?? [], zone: local)
        guard edit.repeats || event.repeatLines.map(\.uncounted) != old?.repeatLines.map(\.uncounted) else { return }
        let placed = RepeatRules(lines: event.repeatLines, placement: Placement(start: start, zone: local, allDay: event.start.isDay))
        rules = following == nil ? placed.lines : placed.countedAsUntil().lines
    }
}

private extension PhoneEventID {
    var target: PhoneChange.Target { slot.map { .occurrence(item, $0) } ?? .item(item) }
}

private extension Event {
    var repeatLines: [String] { (recurrence ?? []).filter { $0.hasPrefix("RRULE:") } }
}

private extension String {
    var uncounted: String { replacing(/;COUNT=\d+/, with: "") }
}

extension EventEdit {
    public func saved(in calendar: String?) -> EventEdit { PhoneCalendars.has(calendar) ? forPhone : self }

    var forPhone: EventEdit {
        var edit = self
        (edit.guests, edit.optionalGuests, edit.removeGuests, edit.attachments, edit.removeAttachments) = ([], [], [], [], [])
        (edit.guestsCanModify, edit.guestsCanInviteOthers, edit.guestsCanSeeOtherGuests) = (nil, nil, nil)
        (edit.meet, edit.colorId, edit.visibility, edit.kind, edit.autoDecline, edit.properties, edit.endZone) = (nil, nil, nil, nil, nil, nil, nil)
        return edit
    }
}
