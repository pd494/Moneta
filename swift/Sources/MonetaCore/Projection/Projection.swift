struct ProjectedEvent: Sendable, Hashable {
    var event: Event
    var sync: SyncMark
}

enum Projection {
    static func fold(remote: [Event], pending: [ProviderOp]) -> [EventID: ProjectedEvent] {
        var events = Dictionary(remote.map { ($0.id, ProjectedEvent(event: $0, sync: .synced)) }) { $1 }
        for op in pending {
            let id = op.address.event
            switch op {
            case .insert(let event, _):
                events[id] = ProjectedEvent(event: event, sync: .pending)
            case .patch(_, let patch, _):
                events[id] = events[id].map { ProjectedEvent(event: patch.applied(to: $0.event), sync: .pending) }
            case .delete:
                events[id] = nil
            }
        }
        return events
    }
}
