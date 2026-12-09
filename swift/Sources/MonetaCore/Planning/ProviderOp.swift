struct EventAddress: Sendable, Hashable, Codable {
    let calendar: CalendarID
    let event: EventID
}

enum ProviderOp: Sendable, Hashable, Codable {
    case insert(Event, notify: GuestNotice)
    case patch(EventAddress, EventPatch, notify: GuestNotice)
    case delete(EventAddress, notify: GuestNotice)
    case respond(EventAddress, Response)

    var address: EventAddress {
        switch self {
        case .insert(let event, _): EventAddress(calendar: event.calendar, event: event.id)
        case .patch(let address, _, _), .delete(let address, _), .respond(let address, _): address
        }
    }

    var action: OutboxItem.Action {
        switch self {
        case .insert: .insert
        case .patch: .patch
        case .delete: .delete
        case .respond: .respond
        }
    }
}

struct Lane: Sendable, Hashable {
    let rawValue: String

    static func event(_ id: EventID) -> Lane { Lane(rawValue: "event:\(id)") }
}
