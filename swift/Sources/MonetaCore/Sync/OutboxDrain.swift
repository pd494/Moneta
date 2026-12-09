struct OutboxDrain {
    let store: Store
    let provider: any CalendarProvider

    func run() async throws(MonetaError) {
        var blocked: Set<Lane> = []
        for entry in try await store.read({ try $0.outbox() }) {
            guard entry.state == .ready, !blocked.contains(entry.lane) else {
                blocked.insert(entry.lane)
                continue
            }
            let result: Result<ProviderOutcome, ProviderError>
            do { result = .success(try await provider.perform(entry.op)) } catch { result = .failure(error) }
            switch Settlement(entry.op, result) {
            case .confirmed(let outcome):
                try await store.sync { try $0.confirm(entry, outcome) }
            case .retry:
                blocked.insert(entry.lane)
                try await store.sync { try $0.recordAttempt(entry) }
            case .failed:
                blocked.insert(entry.lane)
                try await store.sync { try $0.fail(entry) }
            }
        }
    }
}

enum Settlement {
    case confirmed(ProviderOutcome)
    case retry
    case failed

    init(_ op: ProviderOp, _ result: Result<ProviderOutcome, ProviderError>) {
        switch (op, result) {
        case (_, .success(let outcome)):
            self = .confirmed(outcome)
        case (.insert(let event, _), .failure(.alreadyExists)):
            self = .confirmed(.event(event, remoteID: event.id.rawValue))
        case (.delete(let address, _), .failure(.notFound)), (.delete(let address, _), .failure(.gone)):
            self = .confirmed(.removed(address.event))
        case (_, .failure(.transient)):
            self = .retry
        case (_, .failure):
            self = .failed
        }
    }
}
