enum Planner {
    static let maximumGuests = 200

    static func plan(_ command: Command, in snapshot: PlanningSnapshot, ids: IDSource) throws(MonetaError) -> Plan {
        switch command {
        case .event(.create(let draft)): try create(draft, in: snapshot, ids: ids)
        case .event(.edit(let target, let notify, let edit)): try self.edit(target, notify: notify, edit, in: snapshot)
        case .event(.delete(let target, let notify)): try delete(target, notify: notify, in: snapshot)
        case .event(.respond): throw .unsupported(.rsvp)
        case .event(.duplicate), .event(.transfer): throw .unsupported(.copyAndMove)
        case .todo: throw .unsupported(.todos)
        case .undo(let receipt): try undo(receipt, in: snapshot)
        }
    }

    private static func undo(_ receipt: ReceiptID, in snapshot: PlanningSnapshot) throws(MonetaError) -> Plan {
        guard let undo = snapshot.undo else { throw .receiptNotFound(receipt) }
        return Plan(lane: undo.lane, ops: undo.ops, undo: nil, created: [], undoing: receipt)
    }

    private static func create(_ draft: EventDraft, in snapshot: PlanningSnapshot, ids: IDSource) throws(MonetaError) -> Plan {
        guard draft.recurrence == nil else { throw .unsupported(.recurringEvents) }
        guard draft.kind.canBeCreated else { throw .kindCannotBeCreated(draft.kind.name) }
        let event = Event(
            id: ids.event(),
            calendar: draft.calendar,
            title: draft.title,
            time: draft.time,
            kind: draft.kind,
            location: draft.location,
            notes: draft.notes,
            attendees: draft.attendees,
            guestPermissions: draft.guestPermissions,
            reminders: draft.reminders,
            conference: draft.conference,
            appearance: draft.appearance,
            visibility: draft.kind.forcedVisibility ?? draft.visibility,
            availability: draft.kind.forcedAvailability ?? draft.availability,
            attachments: draft.attachments
        )
        try validate(event, in: snapshot)
        return Plan(
            lane: .event(event.id),
            ops: [.insert(event, notify: draft.notify)],
            undo: [.delete(event.address, notify: draft.notify)],
            created: [.event(event.id)]
        )
    }

    private static func edit(
        _ target: EventTarget, notify: GuestNotice, _ edit: (inout Event) -> Void, in snapshot: PlanningSnapshot
    ) throws(MonetaError) -> Plan {
        let before = try single(target, in: snapshot)
        var after = before
        edit(&after)
        guard after.id == before.id, after.calendar == before.calendar, after.role == before.role else {
            throw .identityIsFixed
        }
        guard after.kind.name == before.kind.name else { throw .kindIsFixed }
        let patch = EventPatch(from: before, to: after)
        if let field = patch.fields.first(where: { !before.kind.editableFields.contains($0) }) {
            throw .fieldNotEditable(field, before.kind.name)
        }
        try validate(after, in: snapshot)
        let changed = !patch.isEmpty
        return Plan(
            lane: .event(before.id),
            ops: changed ? [.patch(before.address, patch, notify: notify)] : [],
            undo: changed ? [.patch(before.address, patch.reverting(before), notify: notify)] : nil,
            created: []
        )
    }

    private static func delete(_ target: EventTarget, notify: GuestNotice, in snapshot: PlanningSnapshot) throws(MonetaError) -> Plan {
        let before = try single(target, in: snapshot)
        try writableCalendar(before.calendar, in: snapshot)
        return Plan(
            lane: .event(before.id),
            ops: [.delete(before.address, notify: notify)],
            undo: [.insert(before, notify: notify)],
            created: []
        )
    }

    private static func single(_ target: EventTarget, in snapshot: PlanningSnapshot) throws(MonetaError) -> Event {
        guard case .event(let id) = target else { throw .unsupported(.recurringEvents) }
        guard let event = snapshot.events[id] else { throw .eventNotFound(id) }
        guard event.role == .single else { throw .unsupported(.recurringEvents) }
        return event
    }

    private static func validate(_ event: Event, in snapshot: PlanningSnapshot) throws(MonetaError) {
        let calendar = try writableCalendar(event.calendar, in: snapshot)
        let kind = event.kind.name
        guard event.kind.accepts(event.time) else { throw .kindRejectsTime(kind) }
        guard [.standard, .fromGmail].contains(kind) || calendar.isPrimary else {
            throw .specialKindNeedsPrimaryCalendar(kind)
        }
        guard event.attendees.count <= maximumGuests else { throw .tooManyGuests(event.attendees.count) }
    }

    @discardableResult
    private static func writableCalendar(_ id: CalendarID, in snapshot: PlanningSnapshot) throws(MonetaError) -> CalendarEntry {
        guard let calendar = snapshot.calendars[id] else { throw .calendarNotFound(id) }
        guard calendar.access.canEditEvents else { throw .calendarIsReadOnly(id) }
        return calendar
    }
}

extension Event {
    var address: EventAddress { EventAddress(calendar: calendar, event: id) }
}
