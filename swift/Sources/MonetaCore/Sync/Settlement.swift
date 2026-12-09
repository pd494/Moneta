import Foundation

enum Settlement {
    case confirmed(ProviderOutcome)
    case retry(after: TimeInterval?, reason: String)
    case failed(reason: String)

    init(_ op: ProviderOp, _ result: Result<ProviderOutcome, ProviderError>) {
        switch (op, result) {
        case (_, .success(let outcome)):
            self = .confirmed(outcome)
        case (.insert(let event, _), .failure(.alreadyExists)):
            self = .confirmed(.event(event, remoteID: event.occurrenceID.stableID))
        case (.delete(let address, _), .failure(.notFound)), (.delete(let address, _), .failure(.gone)):
            self = .confirmed(address.removal)
        case (_, .failure(.transient(let reason, let retryAfter))):
            self = .retry(after: retryAfter, reason: reason)
        case (_, .failure(let error)):
            self = .failed(reason: error.message)
        }
    }
}
