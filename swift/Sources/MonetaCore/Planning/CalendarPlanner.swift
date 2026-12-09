extension Planner {
    static func plan(_ command: CalendarCommand, in snapshot: PlanningSnapshot, ids: IDSource) throws(MonetaError) -> Plan {
        switch command {
        case .create(let draft):
            try validate(name: draft.name)
            return Plan(lane: .newCalendar(ids.event()), ops: [.calendar(.create(draft))], undo: nil, created: [])
        case .edit(let id, let edit):
            return try editCalendar(id, edit, in: snapshot)
        case .delete(let id):
            let calendar = try owned(id, in: snapshot)
            guard !calendar.isPrimary else { throw .primaryCalendarIsFixed(id) }
            return plan(.delete(id), on: id)
        case .clear(let id):
            guard try owned(id, in: snapshot).isPrimary else { throw .clearNeedsPrimaryCalendar(id) }
            return plan(.clear(id), on: id)
        case .subscribe(let id):
            return plan(.subscribe(id), on: id, undo: .unsubscribe(id))
        case .unsubscribe(let id):
            guard let calendar = snapshot.calendars[id] else { throw .calendarNotFound(id) }
            guard calendar.access != .owner else { throw .calendarIsOwned(id) }
            return plan(.unsubscribe(id), on: id, undo: .subscribe(id))
        case .share(let id, let scope, let role):
            _ = try owned(id, in: snapshot)
            guard scope != .default || [.freeBusyReader, .reader].contains(role) else { throw .roleNotAllowed(scope, role) }
            return plan(.share(id, AclRule(scope: scope, role: role)), on: id)
        case .unshare(let id, let scope):
            _ = try owned(id, in: snapshot)
            return plan(.unshare(id, scope), on: id)
        case .transfer(let id, let email):
            guard try !owned(id, in: snapshot).isPrimary else { throw .primaryCalendarIsFixed(id) }
            return plan(.transferOwnership(id, to: email), on: id)
        }
    }

    private static func editCalendar(
        _ id: CalendarID, _ edit: (inout CalendarEntry) -> Void, in snapshot: PlanningSnapshot
    ) throws(MonetaError) -> Plan {
        guard let before = snapshot.calendars[id] else { throw .calendarNotFound(id) }
        var after = before
        edit(&after)
        try validate(name: after.name)
        guard after.defaultReminders.count <= ReminderSet.maximumCount else {
            throw .invalidCalendar(.tooManyReminders(after.defaultReminders.count))
        }
        let patch = CalendarPatch(from: before, to: after)
        guard !patch.changesSharedFields || before.access == .owner else { throw .calendarNeedsOwner(id) }
        guard !patch.isEmpty else { return Plan(lane: .calendar(id), ops: [], undo: nil, created: []) }
        return plan(.update(id, patch), on: id, undo: .update(id, patch.reverting(before)))
    }

    private static func plan(_ op: CalendarOp, on id: CalendarID, undo: CalendarOp? = nil) -> Plan {
        Plan(lane: .calendar(id), ops: [.calendar(op)], undo: undo.map { [.calendar($0)] }, created: [])
    }

    private static func owned(_ id: CalendarID, in snapshot: PlanningSnapshot) throws(MonetaError) -> CalendarEntry {
        guard let calendar = snapshot.calendars[id] else { throw .calendarNotFound(id) }
        guard calendar.access == .owner else { throw .calendarNeedsOwner(id) }
        return calendar
    }

    private static func validate(name: String) throws(MonetaError) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw .invalidCalendar(.emptyCalendarName) }
    }
}
