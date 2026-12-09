public struct EmailAddress: Sendable, Hashable, Codable, LosslessStringConvertible {
    public let rawValue: String

    public init?(_ description: String) {
        let parts = description.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }), parts[1].contains("."),
              !description.contains(where: \.isWhitespace) else { return nil }
        rawValue = description.lowercased()
    }

    public init(from decoder: any Decoder) throws { self = try decoder.decodeString(Self.init) }
    public func encode(to encoder: any Encoder) throws { try encoder.encodeString(rawValue) }
    public var description: String { rawValue }
}
