struct EventAddress: Sendable, Hashable, Codable {
    let calendar: CalendarID
    let target: OccurrenceID

    init(calendar: CalendarID, target: OccurrenceID) {
        self.calendar = calendar
        self.target = target
    }

    init(calendar: CalendarID, event: EventID) {
        self.init(calendar: calendar, target: .event(event))
    }

    var event: EventID {
        switch target {
        case .event(let id): id
        case .instance(let key): key.series
        }
    }

    var removal: ProviderOutcome {
        switch target {
        case .event(let id): .removed(id)
        case .instance(let key): .cancelled(key, calendar: calendar)
        }
    }
}

enum ProviderOp: Sendable, Hashable, Codable {
    case insert(Event, notify: GuestNotice)
    case patch(EventAddress, EventPatch, notify: GuestNotice)
    case delete(EventAddress, notify: GuestNotice)
    case respond(EventAddress, Response)
    case move(EventAddress, to: CalendarID, notify: GuestNotice)
    case calendar(CalendarOp)

    var address: EventAddress? {
        switch self {
        case .insert(let event, _): event.address
        case .patch(let address, _, _), .delete(let address, _), .respond(let address, _), .move(let address, _, _): address
        case .calendar: nil
        }
    }

    var action: OutboxItem.Action {
        switch self {
        case .insert: .insert
        case .patch: .patch
        case .delete: .delete
        case .respond: .respond
        case .move: .move
        case .calendar: .calendar
        }
    }
}

struct Lane: Sendable, Hashable {
    let rawValue: String

    static func event(_ id: EventID) -> Lane { Lane(rawValue: "event:\(id)") }
    static func calendar(_ id: CalendarID) -> Lane { Lane(rawValue: "calendar:\(id.account)/\(id.remote)") }
    static func newCalendar(_ token: EventID) -> Lane { Lane(rawValue: "calendar:new/\(token)") }
}
