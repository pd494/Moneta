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
    let events: [EventID: Event]
    let undo: StoredUndo?
}

struct IDSource: Sendable {
    let event: @Sendable () -> EventID

    static let random = IDSource { EventID.generate() }
}

extension Command {
    var eventIDs: [EventID] {
        switch self {
        case .event(.edit(.event(let id), _, _)), .event(.delete(.event(let id), _)), .event(.respond(.event(let id), _)),
             .event(.move(let id, _, _)), .event(.duplicate(let id, _)): [id]
        case .event(.create(let draft)): draft.id.map { [$0] } ?? []
        case .event, .calendar, .todo, .undo: []
        }
    }

    var undoneReceipt: ReceiptID? {
        if case .undo(let receipt) = self { receipt } else { nil }
    }
}
