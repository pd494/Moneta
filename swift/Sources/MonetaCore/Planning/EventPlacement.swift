extension Planner {
    static func move(
        _ id: EventID, to destination: CalendarID, notify: GuestNotice, in snapshot: PlanningSnapshot
    ) throws(MonetaError) -> Plan {
        let before = try single(.event(id), in: snapshot)
        try writableCalendar(before.calendar, in: snapshot)
        try writableCalendar(destination, in: snapshot)
        guard before.kind.name == .standard else { throw .kindCannotMoveOrCopy(before.kind.name) }
        guard destination != before.calendar else { return Plan(lane: .event(id), ops: [], undo: nil, created: []) }
        return Plan(
            lane: .event(id),
            ops: [.move(before.address, to: destination, notify: notify)],
            undo: [.move(EventAddress(calendar: destination, event: id), to: before.calendar, notify: notify)],
            created: []
        )
    }

    static func duplicate(
        _ id: EventID, into destination: CalendarID, in snapshot: PlanningSnapshot, ids: IDSource
    ) throws(MonetaError) -> Plan {
        let original = try single(.event(id), in: snapshot)
        guard original.kind.name == .standard else { throw .kindCannotMoveOrCopy(original.kind.name) }
        let appearance: Appearance = if case .label = original.appearance, destination != original.calendar {
            .calendarDefault
        } else {
            original.appearance
        }
        let copy = Event(
            id: ids.event(),
            calendar: destination,
            title: original.title,
            time: original.time,
            location: original.location,
            notes: original.notes,
            guestPermissions: original.guestPermissions,
            reminders: original.reminders,
            appearance: appearance,
            visibility: original.visibility,
            availability: original.availability,
            attachments: original.attachments
        )
        try validate(copy, in: snapshot)
        return Plan(
            lane: .event(copy.id),
            ops: [.insert(copy, notify: .none)],
            undo: [.delete(copy.address, notify: .none)],
            created: [.event(copy.id)]
        )
    }
}
