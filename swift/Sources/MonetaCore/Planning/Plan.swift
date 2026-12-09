struct Plan: Sendable {
    let lane: Lane
    let ops: [ProviderOp]
    let undo: [ProviderOp]?
    let created: [CreatedEntity]
    var undoing: ReceiptID?
}

struct StoredUndo: Sendable {
    let lane: Lane
    let ops: [ProviderOp]
}

struct PlanningSnapshot: Sendable {
    let calendars: [CalendarID: CalendarEntry]
    let projection: Projection
    let undo: StoredUndo?

    var events: [EventID: Event] { projection.events.mapValues(\.event) }
}

struct IDSource: Sendable {
    let event: @Sendable () -> EventID

    static let random = IDSource { EventID.generate() }
}

extension Command {
    var eventIDs: [EventID] {
        switch self {
        case .event(.edit(let target, _, _)), .event(.delete(let target, _)): [target.event]
        case .event(.respond(.event(let id), _)), .event(.move(let id, _, _)), .event(.duplicate(let id, _)): [id]
        case .event(.create(let draft)): draft.id.map { [$0] } ?? []
        case .event, .calendar, .todo, .list, .undo: []
        }
    }

    var undoneReceipt: ReceiptID? {
        if case .undo(let receipt) = self { receipt } else { nil }
    }
}

extension EventTarget {
    var event: EventID {
        switch self {
        case .event(let id): id
        case .occurrence(let key, _): key.series
        }
    }
}
