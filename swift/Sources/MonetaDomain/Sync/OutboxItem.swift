import Foundation

public struct OutboxItem: Sendable, Hashable, Identifiable {
    public struct ID: Sendable, Hashable, LosslessStringConvertible {
        public let seq: Int64

        public init(seq: Int64) { self.seq = seq }

        public init?(_ description: String) {
            guard let seq = Int64(description), seq > 0 else { return nil }
            self.seq = seq
        }

        public var description: String { String(seq) }
    }

    public enum Action: String, Sendable, Hashable { case insert, patch, delete, respond, move, calendar }

    public enum Delivery: Sendable, Hashable {
        case pending
        case backingOff(until: Date)
        case failed
    }

    public let id: ID
    public let lane: String
    public let action: Action
    public let event: EventID?
    public let delivery: Delivery
    public let attempts: Int
    public let lastError: String?

    public init(id: ID, lane: String, action: Action, event: EventID?, delivery: Delivery, attempts: Int, lastError: String?) {
        self.id = id
        self.lane = lane
        self.action = action
        self.event = event
        self.delivery = delivery
        self.attempts = attempts
        self.lastError = lastError
    }
}
