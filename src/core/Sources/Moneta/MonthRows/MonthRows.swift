import Foundation

public struct MonthRows: Equatable, Sendable {
    public static let weeks = -10_000...10_000

    public let height: Double

    public init(height: Double) {
        self.height = height
    }

    public var total: Double { Double(Self.weeks.count) * height }

    public func top(of week: Int) -> Double {
        Double(week - Self.weeks.lowerBound) * height
    }

    public func week(at y: Double) -> Int {
        let week = Self.weeks.lowerBound + Int((y / height).rounded(.down))
        return min(max(week, Self.weeks.lowerBound), Self.weeks.upperBound)
    }

    public func visible(offset: Double, viewport: Double) -> ClosedRange<Int> {
        week(at: offset)...week(at: offset + viewport)
    }

    public func drawn(offset: Double, viewport: Double) -> ClosedRange<Int> {
        week(at: offset - height)...week(at: offset + viewport + height)
    }

    public static func offset(keeping finger: Double, from offset: Double, zoom old: Double, to new: Double) -> Double {
        max(0, (offset + finger) * new / old - finger)
    }
}
