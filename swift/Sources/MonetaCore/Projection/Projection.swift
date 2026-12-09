struct ProjectedEvent: Sendable, Hashable {
    var event: Event
    var sync: SyncMark
}

enum ProjectedInstance: Sendable, Hashable {
    case cancelled
    case edited(ProjectedEvent)
}

enum RemoteRecord: Sendable {
    case event(Event)
    case cancelled(OccurrenceKey)
}

struct Projection: Sendable {
    private(set) var events: [EventID: ProjectedEvent] = [:]
    private(set) var instances: [OccurrenceKey: ProjectedInstance] = [:]

    init(remote: [RemoteRecord], outbox: [OutboxEntry]) {
        for record in remote {
            switch record {
            case .event(let event): put(event, sync: .synced)
            case .cancelled(let key): instances[key] = .cancelled
            }
        }
        for entry in outbox where entry.state == .ready {
            if let op = entry.op.provider { apply(op) }
        }
        for entry in outbox where entry.state == .failed {
            if let target = entry.op.address?.target { markFailed(target) }
        }
    }

    func instance(_ key: OccurrenceKey, time: EventTime? = nil) -> ProjectedEvent? {
        switch instances[key] {
        case .edited(let exception): return exception
        case .cancelled: return nil
        case nil:
            guard let series = events[key.series] else { return nil }
            let event = time.map { series.event.instance(key, time: $0) } ?? series.event.instance(at: key)
            return event.map { ProjectedEvent(event: $0, sync: series.sync) }
        }
    }

    func overrides(of series: EventID) -> [OriginalStart: OccurrenceOverride] {
        var overrides: [OriginalStart: OccurrenceOverride] = [:]
        for (key, state) in instances where key.series == series {
            overrides[key.originalStart] = switch state {
            case .cancelled: .cancelled
            case .edited(let exception): .takesPlace(exception.event.time)
            }
        }
        return overrides
    }

    private mutating func put(_ event: Event, sync: SyncMark) {
        switch event.occurrenceID {
        case .event(let id): events[id] = ProjectedEvent(event: event, sync: sync)
        case .instance(let key): instances[key] = .edited(ProjectedEvent(event: event, sync: sync))
        }
    }

    private mutating func apply(_ op: ProviderOp) {
        guard let target = op.address?.target else { return }
        switch (op, target) {
        case (.insert(let event, _), _):
            put(event, sync: .pending)
        case (.patch(_, let patch, _), _):
            update(target) { patch.applied(to: $0) }
        case (.respond(_, let response), _):
            update(target) { $0.responding(response) }
        case (.move(_, let destination, _), _):
            update(target) { $0.moved(to: destination) }
        case (.delete, .event(let id)):
            events[id] = nil
        case (.delete, .instance(let key)):
            instances[key] = .cancelled
        case (.calendar, _):
            break
        }
    }

    private mutating func update(_ target: OccurrenceID, _ change: (Event) -> Event) {
        switch target {
        case .event(let id):
            events[id] = events[id].map { ProjectedEvent(event: change($0.event), sync: .pending) }
        case .instance(let key):
            if let base = instance(key) { put(change(base.event), sync: .pending) }
        }
    }

    private mutating func markFailed(_ target: OccurrenceID) {
        switch target {
        case .event(let id):
            events[id]?.sync = .failed
        case .instance(let key):
            if case .edited(var exception) = instances[key] {
                exception.sync = .failed
                instances[key] = .edited(exception)
            }
        }
    }
}
