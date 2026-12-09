struct Plan: Sendable {
    let lane: Lane
    let ops: [OutboxOp]
    let undo: [OutboxOp]?
    let created: [CreatedEntity]
    var undoing: ReceiptID?
}

extension Plan {
    init(lane: Lane, ops: [ProviderOp], undo: [ProviderOp]?, created: [CreatedEntity]) {
        self.init(lane: lane, ops: ops.map(OutboxOp.provider), undo: undo?.map(OutboxOp.provider), created: created)
    }

    init(record: RecordKey, patches: [RecordPatch], undo: [RecordPatch]?, created: [CreatedEntity] = []) {
        self.init(lane: .record(record), ops: patches.map(OutboxOp.record), undo: undo?.map(OutboxOp.record), created: created)
    }
}

struct StoredUndo: Sendable {
    let lane: Lane
    let ops: [OutboxOp]
}

struct PlanningSnapshot: Sendable {
    let calendars: [CalendarID: CalendarEntry]
    let projection: Projection
    let records: RecordProjection
    let undo: StoredUndo?

    var events: [EventID: Event] { projection.events.mapValues(\.event) }
}

struct IDSource: Sendable {
    private static let tokenDigits = Array("0123456789abcdefghijklmnopqrstuv")

    let event: @Sendable () -> EventID
    let token: @Sendable () -> String

    static let random = IDSource(
        event: { EventID.generate() },
        token: { String((0..<16).map { _ in tokenDigits[Int.random(in: 0..<tokenDigits.count)] }) }
    )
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
