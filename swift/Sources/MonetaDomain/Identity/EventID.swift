import Foundation

public struct EventID: Sendable, Hashable, Codable, LosslessStringConvertible {
    private static let digits = Array("0123456789abcdefghijklmnopqrstuv")

    public let rawValue: String

    public init?(_ description: String) {
        guard (5...1024).contains(description.count), description.allSatisfy(Self.digits.contains) else { return nil }
        rawValue = description
    }

    private init(generated: String) { rawValue = generated }

    public static func generate(at now: Date = .now) -> EventID {
        let millis = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        let time = (0..<10).reversed().map { digits[Int((millis >> UInt64($0 * 5)) & 31)] }
        let random = (0..<16).map { _ in digits[Int.random(in: 0..<32)] }
        return EventID(generated: String(time + random))
    }

    public init(from decoder: any Decoder) throws { self = try decoder.decodeString(Self.init) }
    public func encode(to encoder: any Encoder) throws { try encoder.encodeString(rawValue) }
    public var description: String { rawValue }
}
