public struct CalendarColor: Sendable, Hashable, Codable, LosslessStringConvertible {
    public let rawValue: String

    public init?(_ description: String) {
        guard description.count == 7, description.first == "#", description.dropFirst().allSatisfy(\.isHexDigit) else { return nil }
        rawValue = description.lowercased()
    }

    public init(from decoder: any Decoder) throws { self = try decoder.decodeString(Self.init) }
    public func encode(to encoder: any Encoder) throws { try encoder.encodeString(rawValue) }
    public var description: String { rawValue }
}
