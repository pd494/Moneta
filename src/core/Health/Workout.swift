import Foundation

public struct Workout: Hashable, Sendable {
    private static let sameOverlap = 0.5

    public let id: String
    public let name: String?
    public let start, end: Date
    public let active: TimeInterval
    public let meters: Double?
    public let calories: Double?
    public let heartRate: Double?
    public let source: String
    let app: String

    public init(
        id: String, name: String?, start: Date, end: Date, active: TimeInterval, meters: Double? = nil, calories: Double? = nil, heartRate: Double? = nil,
        app: String, source: String
    ) {
        (self.id, self.name, self.start, self.end, self.active) = (id, name, start, end, active)
        (self.meters, self.calories, self.heartRate, self.app, self.source) = (meters, calories, heartRate, app, source)
    }

    public static func withoutCopies(_ workouts: [Workout]) -> [Workout] {
        var kept: [Workout] = []
        for workout in workouts.sorted(by: { ($0.detail, $0.active, $1.id) > ($1.detail, $1.active, $0.id) }) where !kept.contains(where: workout.isCopy) {
            kept.append(workout)
        }
        return kept.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private var detail: Int { (name == nil ? 0 : 1) + [meters, calories, heartRate].count { $0 != nil } }

    private func isCopy(of other: Workout) -> Bool {
        guard app != other.app else { return false }
        let shared = min(end, other.end).timeIntervalSince(max(start, other.start))
        return shared > 0 && shared >= Self.sameOverlap * max(end.timeIntervalSince(start), other.end.timeIntervalSince(other.start))
    }
}
