public enum Appearance: Sendable, Hashable, Codable {
    case calendarDefault
    case palette(ColorKey)
    case label(LabelID)
}

public struct ColorKey: Sendable, Hashable, Codable {
    public let rawValue: String

    public init(_ rawValue: String) { self.rawValue = rawValue }
}
