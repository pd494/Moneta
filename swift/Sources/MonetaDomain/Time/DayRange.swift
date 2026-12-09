public struct DayRange: Sendable, Hashable, Codable {
    public let first: CivilDate
    public let endExclusive: CivilDate

    public init(first: CivilDate, endExclusive: CivilDate) throws(DomainError) {
        guard endExclusive > first else { throw .endNotAfterStart }
        self.first = first
        self.endExclusive = endExclusive
    }

    public init(day: CivilDate) {
        first = day
        endExclusive = day.adding(days: 1)
    }

    public var dayCount: Int { first.days(until: endExclusive) }

    private enum CodingKeys: CodingKey { case first, endExclusive }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            first: container.decode(CivilDate.self, forKey: .first),
            endExclusive: container.decode(CivilDate.self, forKey: .endExclusive)
        )
    }
}
