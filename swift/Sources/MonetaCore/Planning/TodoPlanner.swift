import Foundation

extension Planner {
    static let estimateMinutes = 1...1440
    static let defaultBlockLength = Duration.seconds(30 * 60)

    static func plan(_ command: TodoCommand, in snapshot: PlanningSnapshot, ids: IDSource, now: Date) throws(MonetaError) -> Plan {
        let records = snapshot.records
        switch command {
        case .create(let draft):
            let list = draft.list ?? .inbox
            let todo = Todo(
                id: newID(ids), list: list, order: try place(.bottom(of: list), moving: nil, in: records).order, title: draft.title,
                notes: draft.notes, due: draft.due, estimate: draft.estimate, repeat: draft.repeat
            )
            try validate(todo)
            let key = RecordKey.todo(todo.id)
            return Plan(record: key, patches: [set(todo.recordBody.present, on: key, ids)], undo: [delete(key, ids)], created: [.todo(todo.id)])
        case .edit(let id, let edit):
            return try change(id, in: records, ids: ids, edit)
        case .complete(let id):
            return try change(id, in: records, ids: ids) { $0.completedAt = $0.completedAt ?? now }
        case .reopen(let id):
            return try change(id, in: records, ids: ids) { $0.completedAt = nil }
        case .delete(let id):
            let before = try todo(id, in: records)
            let copy = Todo(
                id: newID(ids), list: before.list, order: before.order, title: before.title, notes: before.notes, due: before.due,
                estimate: before.estimate, completedAt: before.completedAt, repeat: before.repeat, source: before.source
            )
            return Plan(record: .todo(id), patches: [delete(.todo(id), ids)], undo: [set(copy.recordBody.present, on: .todo(copy.id), ids)])
        case .move(let id, let placement):
            let (list, order) = try place(placement, moving: id, in: records)
            return try change(id, in: records, ids: ids) { todo in
                todo.list = list
                todo.order = order
            }
        case .timeBlock(let id, let calendar, let start, let length):
            return try block(try todo(id, in: records), in: calendar, from: start, length: length, snapshot: snapshot, ids: ids)
        }
    }

    static func plan(_ command: TodoListCommand, in snapshot: PlanningSnapshot, ids: IDSource) throws(MonetaError) -> Plan {
        let records = snapshot.records
        switch command {
        case .create(let name):
            try validate(listName: name)
            let list = TodoList(id: newID(ids), name: name, order: try place(.last, moving: nil, in: records))
            let key = RecordKey.list(list.id)
            return Plan(record: key, patches: [set(list.recordBody, on: key, ids)], undo: [set(["archived": .bool(true)], on: key, ids)])
        case .rename(let id, let name):
            try validate(listName: name)
            let before = try list(id, in: records)
            var after = before
            after.name = name
            return update(.list(id), from: before.recordBody, to: after.recordBody, ids: ids)
        case .delete(let id):
            guard id != .inbox else { throw .inboxIsFixed }
            let body = try list(id, in: records).recordBody
            return update(.list(id), from: body, to: body.merging(["archived": .bool(true)]) { $1 }, ids: ids)
        case .move(let id, let placement):
            let before = try list(id, in: records)
            var after = before
            after.order = try place(placement, moving: id, in: records)
            return update(.list(id), from: before.recordBody, to: after.recordBody, ids: ids)
        }
    }

    private static func block(
        _ todo: Todo, in calendar: CalendarID, from start: Date, length: Duration?, snapshot: PlanningSnapshot, ids: IDSource
    ) throws(MonetaError) -> Plan {
        let span = length ?? todo.estimate ?? defaultBlockLength
        try validate(estimate: span)
        let zone = try writableCalendar(calendar, in: snapshot).timeZone
        let time: EventTime
        do {
            time = .timed(try TimedRange(start: start, end: start + TimeInterval(span.components.seconds), zone: zone))
        } catch {
            throw .invalidTodo(error)
        }
        let event = Event(
            id: ids.event(), calendar: calendar, title: todo.title, time: time, notes: todo.notes, todo: TodoLink(todo: todo.id)
        )
        return Plan(
            lane: .event(event.id),
            ops: [.insert(event, notify: .none)],
            undo: [.delete(event.address, notify: .none)],
            created: [.event(event.id)]
        )
    }

    private static func change(
        _ id: TodoID, in records: RecordProjection, ids: IDSource, _ edit: (inout Todo) -> Void
    ) throws(MonetaError) -> Plan {
        let before = try todo(id, in: records)
        var after = before
        edit(&after)
        guard after.id == before.id else { throw .identityIsFixed }
        guard after.list == before.list || records.lists[after.list] != nil else { throw .listNotFound(after.list) }
        try validate(after)
        return update(.todo(id), from: before.recordBody, to: after.recordBody, ids: ids)
    }

    private static func update(_ key: RecordKey, from before: RecordBody, to after: RecordBody, ids: IDSource) -> Plan {
        let changed = after.filter { before[$0.key] != $0.value }
        guard !changed.isEmpty else { return Plan(record: key, patches: [], undo: nil) }
        return Plan(
            record: key, patches: [set(changed, on: key, ids)], undo: [set(before.filter { changed[$0.key] != nil }, on: key, ids)]
        )
    }

    private static func place(
        _ placement: TodoPlacement, moving id: TodoID?, in records: RecordProjection
    ) throws(MonetaError) -> (list: TodoListID, order: OrderKey) {
        let list = switch placement {
        case .top(let list), .bottom(let list): list
        case .before(let neighbor), .after(let neighbor): try todo(neighbor, in: records).list
        }
        guard records.lists[list] != nil else { throw .listNotFound(list) }
        let siblings = records.todos(in: list).filter { $0.id != id }
        let slot: Slot = switch placement {
        case .top: .first
        case .bottom: .last
        case .before(let neighbor): .before(try position(of: neighbor, in: siblings))
        case .after(let neighbor): .after(try position(of: neighbor, in: siblings))
        }
        return (list, try orderKey(slot, among: siblings.map(\.order)))
    }

    private static func place(_ placement: ListPlacement, moving id: TodoListID?, in records: RecordProjection) throws(MonetaError) -> OrderKey {
        let siblings = records.sortedLists.filter { $0.id != id }
        func position(of neighbor: TodoListID) throws(MonetaError) -> Int {
            guard let index = siblings.firstIndex(where: { $0.id == neighbor }) else { throw .listNotFound(neighbor) }
            return index
        }
        let slot: Slot = switch placement {
        case .first: .first
        case .last: .last
        case .before(let neighbor): .before(try position(of: neighbor))
        case .after(let neighbor): .after(try position(of: neighbor))
        }
        return try orderKey(slot, among: siblings.map(\.order))
    }

    private enum Slot {
        case first, last, before(Int), after(Int)
    }

    private static func orderKey(_ slot: Slot, among siblings: [OrderKey]) throws(MonetaError) -> OrderKey {
        let (low, high): (OrderKey?, OrderKey?) = switch slot {
        case .first: (nil, siblings.first)
        case .last: (siblings.last, nil)
        case .before(let index): (index > 0 ? siblings[index - 1] : nil, siblings[index])
        case .after(let index): (siblings[index], index + 1 < siblings.count ? siblings[index + 1] : nil)
        }
        guard let key = OrderKey.between(low, high) else { throw .orderKeysExhausted }
        return key
    }

    private static func position(of neighbor: TodoID, in siblings: [Todo]) throws(MonetaError) -> Int {
        guard let index = siblings.firstIndex(where: { $0.id == neighbor }) else { throw .todoNotFound(neighbor) }
        return index
    }

    private static func todo(_ id: TodoID, in records: RecordProjection) throws(MonetaError) -> Todo {
        guard let item = records.todos[id] else { throw .todoNotFound(id) }
        return item.todo
    }

    private static func list(_ id: TodoListID, in records: RecordProjection) throws(MonetaError) -> TodoList {
        guard let list = records.lists[id] else { throw .listNotFound(id) }
        return list
    }

    private static func validate(_ todo: Todo) throws(MonetaError) {
        guard !todo.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw .invalidTodo(.emptyTitle) }
        if let estimate = todo.estimate { try validate(estimate: estimate) }
    }

    private static func validate(estimate: Duration) throws(MonetaError) {
        let minutes = Int(estimate.components.seconds / 60)
        guard estimateMinutes.contains(minutes), estimate == .seconds(minutes * 60) else {
            throw .invalidTodo(.estimateOutOfRange(minutes: minutes))
        }
    }

    private static func validate(listName name: String) throws(MonetaError) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw .invalidTodo(.emptyTitle) }
    }

    private static func set(_ fields: RecordBody, on key: RecordKey, _ ids: IDSource) -> RecordPatch {
        RecordPatch(patchID: ids.token(), record: key, change: .set(fields))
    }

    private static func delete(_ key: RecordKey, _ ids: IDSource) -> RecordPatch {
        RecordPatch(patchID: ids.token(), record: key, change: .delete)
    }

    private static func newID<Kind>(_ ids: IDSource) -> Identifier<Kind> {
        guard let id = Identifier<Kind>(ids.token()) else { preconditionFailure("A token is never empty and has no spaces.") }
        return id
    }
}

private extension RecordBody {
    var present: RecordBody { filter { $0.value != .null } }
}
