import Foundation

enum Settlement<Outcome: Sendable>: Sendable {
    case confirmed(Outcome)
    case retry(after: TimeInterval?, reason: String)
    case failed(reason: String)

    init(failure error: ProviderError) {
        if case .transient(let reason, let retryAfter) = error {
            self = .retry(after: retryAfter, reason: reason)
        } else {
            self = .failed(reason: error.message)
        }
    }
}

extension Settlement where Outcome == ProviderOutcome {
    init(_ op: ProviderOp, _ result: Result<ProviderOutcome, ProviderError>) {
        switch (op, result) {
        case (_, .success(let outcome)):
            self = .confirmed(outcome)
        case (.insert(let event, _), .failure(.alreadyExists)):
            self = .confirmed(.event(event, remoteID: event.occurrenceID.stableID))
        case (.delete(let address, _), .failure(.notFound)), (.delete(let address, _), .failure(.gone)):
            self = .confirmed(address.removal)
        case (_, .failure(let error)):
            self.init(failure: error)
        }
    }
}
