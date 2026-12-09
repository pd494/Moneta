import Foundation

public struct TimedRange: Sendable, Hashable, Codable {
    public let start: Date
    public let end: Date
    public let startZone: TimeZone
    public let endZone: TimeZone

    public init(start: Date, end: Date, zone: TimeZone) throws(DomainError) {
        try self.init(start: start, end: end, startZone: zone, endZone: zone)
    }

    public init(start: Date, end: Date, startZone: TimeZone, endZone: TimeZone) throws(DomainError) {
        guard end > start else { throw .endNotAfterStart }
        self.start = start
        self.end = end
        self.startZone = startZone
        self.endZone = endZone
    }

    public var hasOneZone: Bool { startZone == endZone }

    private enum CodingKeys: CodingKey { case start, end, startZone, endZone }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            start: container.decode(Date.self, forKey: .start),
            end: container.decode(Date.self, forKey: .end),
            startZone: container.decode(TimeZone.self, forKey: .startZone),
            endZone: container.decode(TimeZone.self, forKey: .endZone)
        )
    }
}
