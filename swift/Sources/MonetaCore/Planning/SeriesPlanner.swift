import Foundation

extension Planner {
    static func editOccurrence(
        _ key: OccurrenceKey, _ scope: EditScope, notify: GuestNotice, _ edit: (inout Event) -> Void,
        in snapshot: PlanningSnapshot, ids: IDSource
    ) throws(MonetaError) -> Plan {
        let (series, before) = try occurrence(key, in: snapshot)
        let change = try edited(before, edit, in: snapshot)
        let lane = Lane.event(series.id)
        guard !change.isEmpty else { return Plan(lane: lane, ops: [], undo: nil, created: []) }
        let instance = EventAddress(calendar: series.calendar, target: .instance(key))
        switch resolved(scope, key, of: series) {
        case .this:
            return Plan(
                lane: lane, ops: [.patch(instance, change, notify: notify)],
                undo: [.patch(instance, change.reverting(before), notify: notify)], created: []
            )
        case .all:
            let master = try shifted(series, from: before, by: change)
            try requireEditable(master, kind: series.kind)
            try validate(master.applied(to: series), in: snapshot)
            var ops: [ProviderOp] = master.isEmpty ? [] : [.patch(series.address, master, notify: notify)]
            var undo: [ProviderOp] = master.isEmpty ? [] : [.patch(series.address, master.reverting(series), notify: notify)]
            if case .edited = snapshot.projection.instances[key], !change.fields.contains(.time) {
                ops.append(.patch(instance, change, notify: notify))
                undo.append(.patch(instance, change.reverting(before), notify: notify))
            }
            return Plan(lane: lane, ops: ops, undo: undo, created: [])
        case .thisAndFollowing:
            let (truncation, tail) = try split(series, at: key)
            var next = change.values
            next.id = ids.event()
            next.role = .series(tail)
            next.conference = next.conference.map(renewed)
            try validate(next, in: snapshot)
            return Plan(
                lane: lane,
                ops: [.patch(series.address, truncation, notify: notify), .insert(next, notify: notify)],
                undo: [.delete(next.address, notify: notify), .patch(series.address, truncation.reverting(series), notify: notify)],
                created: [.event(next.id)]
            )
        }
    }

    static func deleteOccurrence(
        _ key: OccurrenceKey, _ scope: EditScope, notify: GuestNotice, in snapshot: PlanningSnapshot
    ) throws(MonetaError) -> Plan {
        let (series, before) = try occurrence(key, in: snapshot)
        try writableCalendar(series.calendar, in: snapshot)
        let lane = Lane.event(series.id)
        switch resolved(scope, key, of: series) {
        case .this:
            let instance = EventAddress(calendar: series.calendar, target: .instance(key))
            return Plan(lane: lane, ops: [.delete(instance, notify: notify)], undo: [.insert(before, notify: notify)], created: [])
        case .thisAndFollowing:
            let (truncation, _) = try split(series, at: key)
            return Plan(
                lane: lane, ops: [.patch(series.address, truncation, notify: notify)],
                undo: [.patch(series.address, truncation.reverting(series), notify: notify)], created: []
            )
        case .all:
            return Plan(lane: lane, ops: [.delete(series.address, notify: notify)], undo: [.insert(series, notify: notify)], created: [])
        }
    }

    private static func occurrence(_ key: OccurrenceKey, in snapshot: PlanningSnapshot) throws(MonetaError) -> (Event, Event) {
        guard let series = snapshot.projection.events[key.series]?.event else { throw .eventNotFound(key.series) }
        guard let instance = snapshot.projection.instance(key)?.event else { throw .occurrenceNotFound(key) }
        return (series, instance)
    }

    private static func resolved(_ scope: EditScope, _ key: OccurrenceKey, of series: Event) -> EditScope {
        scope == .thisAndFollowing && key.originalStart == series.time.originalStart ? .all : scope
    }

    private static func shifted(_ series: Event, from before: Event, by change: EventPatch) throws(MonetaError) -> EventPatch {
        var after = EventPatch(fields: change.fields.filter { $0 != .time }, values: change.values).applied(to: series)
        if change.fields.contains(.time) {
            guard let time = series.time.shifted(from: before.time, to: change.values.time) else { throw .scopeNotPossible(.all) }
            after.time = time
        }
        return EventPatch(from: series, to: after)
    }

    private static func split(_ series: Event, at key: OccurrenceKey) throws(MonetaError) -> (EventPatch, Recurrence) {
        guard let parts = series.series(zone: .gmt)?.split(at: key.originalStart) else { throw .scopeNotPossible(.thisAndFollowing) }
        var head = series
        head.role = .series(parts.head)
        let truncation = EventPatch(fields: [.recurrence], values: head)
        try requireEditable(truncation, kind: series.kind)
        return (truncation, parts.tail)
    }

    private static func renewed(_ conference: Conference) -> Conference {
        switch conference {
        case .requested(.googleMeet), .ready(.googleMeet, _, _, _), .failed(.googleMeet): .requested(.googleMeet)
        case .requested, .ready, .failed, .link: conference
        }
    }
}
