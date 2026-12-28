import Foundation
import Testing

@testable import Moneta

private func workout(_ id: String, _ start: String, _ end: String, app: String, name: String? = "Run", meters: Double? = nil) throws -> Workout {
    let (start, end) = try (at("2041-03-04 \(start)", newYork), at("2041-03-04 \(end)", newYork))
    return Workout(id: id, name: name, start: start, end: end, active: end.timeIntervalSince(start), meters: meters, app: app, source: app)
}

@Test func theSameWorkoutFromTwoAppsShowsOnce() throws {
    let shown = try Workout.withoutCopies([
        workout("copy", "07:01", "07:45", app: "google", name: nil),
        workout("run", "07:00", "07:44", app: "watch", meters: 8000),
        workout("gym", "18:00", "19:00", app: "google", name: "Strength"),
    ])
    #expect(shown.map(\.id) == ["run", "gym"])
}

@Test func aShortWorkoutInsideALongOneStays() throws {
    let shown = try Workout.withoutCopies([
        workout("hike", "09:00", "13:00", app: "watch"),
        workout("stretch", "11:00", "11:15", app: "phone"),
    ])
    #expect(shown.map(\.id) == ["hike", "stretch"])
}

@Test func twoWorkoutsFromOneAppBothShow() throws {
    let shown = try Workout.withoutCopies([workout("a", "09:00", "10:00", app: "watch"), workout("b", "09:05", "10:00", app: "watch")])
    #expect(shown.map(\.id) == ["a", "b"])
}
