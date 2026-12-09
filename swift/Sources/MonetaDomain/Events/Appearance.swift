public enum Appearance: Sendable, Hashable, Codable {
    case calendarDefault
    case palette(ColorKey)
    case label(LabelID)
}

public struct ColorKey: Sendable, Hashable, Codable {
    public let rawValue: String

    public init(_ rawValue: String) { self.rawValue = rawValue }
}

extension ColorKey {
    public static let paletteNames = [
        "lavender", "sage", "grape", "flamingo", "banana", "tangerine", "peacock", "graphite", "blueberry", "basil", "tomato",
    ]

    public init?(name: String) {
        guard let index = Self.paletteNames.firstIndex(of: name.lowercased()) else { return nil }
        self.init(String(index + 1))
    }

    public var name: String? {
        Int(rawValue).flatMap { Self.paletteNames.indices.contains($0 - 1) ? Self.paletteNames[$0 - 1] : nil }
    }
}
