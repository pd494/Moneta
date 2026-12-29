import Foundation

public struct WorkingHours: Codable, Equatable, Sendable {
    public var start: Int
    public var end: Int
    public var days: [Int]

    public init(start: Int = 540, end: Int = 1020, days: [Int] = [2, 3, 4, 5, 6]) {
        self.start = start
        self.end = end
        self.days = days
    }
}
