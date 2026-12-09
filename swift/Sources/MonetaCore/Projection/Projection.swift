struct ProjectedEvent: Sendable, Hashable {
    var event: Event
    var sync: SyncMark
}

enum Projection {
    static func fold(remote: [Event], outbox: [OutboxEntry]) -> [EventID: ProjectedEvent] {
        var events = Dictionary(remote.map { ($0.id, ProjectedEvent(event: $0, sync: .synced)) }) { $1 }
        for entry in outbox where entry.state == .ready {
            guard let id = entry.op.address?.event else { continue }
            switch entry.op {
            case .insert(let event, _):
                events[id] = ProjectedEvent(event: event, sync: .pending)
            case .patch(_, let patch, _):
                events[id] = events[id].map { ProjectedEvent(event: patch.applied(to: $0.event), sync: .pending) }
            case .respond(_, let response):
                events[id] = events[id].map { ProjectedEvent(event: $0.event.responding(response), sync: .pending) }
            case .move(_, let destination, _):
                events[id] = events[id].map { ProjectedEvent(event: $0.event.moved(to: destination), sync: .pending) }
            case .delete:
                events[id] = nil
            case .calendar:
                continue
            }
        }
        for entry in outbox where entry.state == .failed {
            if let id = entry.op.address?.event { events[id]?.sync = .failed }
        }
        return events
    }
}
