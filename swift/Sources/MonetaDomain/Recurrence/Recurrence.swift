import Foundation

public struct Recurrence: Sendable, Hashable, Codable {
    public let rule: Calendar.RecurrenceRule?
    public let additions: [OriginalStart]
    public let exclusions: [OriginalStart]

    public init(rule: Calendar.RecurrenceRule?, additions: [OriginalStart] = [], exclusions: [OriginalStart] = []) throws(DomainError) {
        guard rule != nil || !additions.isEmpty else { throw .recurrenceWithoutDates }
        self.rule = rule
        self.additions = additions
        self.exclusions = exclusions
    }

    private enum CodingKeys: CodingKey { case rule, additions, exclusions }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            rule: container.decodeIfPresent(Calendar.RecurrenceRule.self, forKey: .rule),
            additions: container.decode([OriginalStart].self, forKey: .additions),
            exclusions: container.decode([OriginalStart].self, forKey: .exclusions)
        )
    }
}
