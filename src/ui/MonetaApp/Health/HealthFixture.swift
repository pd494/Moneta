#if DEBUG
import Foundation
import Moneta

enum HealthFixture {
    private static let data = UserDefaults.standard.string(forKey: "healthData")
    private static let night: [(SleepSample.Stage, Int)] = [
        (.core, 22), (.deep, 48), (.core, 35), (.rem, 14), (.core, 40), (.deep, 31), (.awake, 7), (.core, 52), (.rem, 28), (.core, 46), (.deep, 12), (.core, 38), (.rem, 41), (.awake, 4), (.core, 25),
    ]

    static var entries: [HealthEntry] {
        if data == "none" { return [] }
        return (data == "worst" ? worst : workouts).map(HealthEntry.workout) + sleep.map(HealthEntry.sleep)
    }

    private static func moment(_ days: Int, _ hour: Double) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: Calendar.current.startOfDay(for: .now))! + hour * 3600
    }

    private static func workout(_ name: String?, _ days: Int, _ hour: Double, _ minutes: Double, _ meters: Double? = nil, _ calories: Double? = nil, _ heartRate: Double? = nil, source: String = "Apple Watch") -> Workout {
        let start = moment(days, hour)
        return Workout(id: "\(name ?? "")\(days)\(hour)", name: name, start: start, end: start + minutes * 60, active: minutes * 60, meters: meters, calories: calories, heartRate: heartRate, app: "watch", source: source)
    }

    private static var workouts: [Workout] {
        [0, -7, -14, -21].flatMap { (week: Int) -> [Workout] in
            [
                workout("Run", week, 7.75, 42, 7_200, 512, 152), workout("Strength", week - 1, 18, 55, nil, 340, 118), workout("Swim", week - 2, 7.5, 35, 1_500, 310, 131),
                workout("Yoga", week - 4, 19, 30, nil, 95, 84), workout("Ride", week - 5, 9, 95, 38_400, 840, 139),
            ]
        }
    }

    private static var worst: [Workout] {
        [
            workout(nil, 0, 6, 3), workout("Cross-country skiing", 0, 8, 210, 1_042_000, 12_840, 201, source: "Aleksandra Wiśniewska-Kowalczyk's Apple Watch Ultra"),
            workout("Walk", 0, 8.1, 20, 900), workout("Wheelchair push", -1, 12, 45, 4_000, 0.2, 60), workout("Australian football", -1, 23.5, 80, 0, 640),
        ]
    }

    private static var sleep: [Sleep] {
        Sleep.sessions(from: (-27...0).flatMap { day in
            var start = moment(day - 1, 23 + Double(abs(day * 7) % 5) * 0.3)
            let offset = abs(day) % 4
            let bed = start - 15 * 60
            let source = data == "worst" ? "Aleksandra Wiśniewska-Kowalczyk's Apple Watch Ultra" : "Apple Watch"
            let stages = (night.dropFirst(offset) + night.prefix(offset)).map { stage, minutes in
                defer { start += TimeInterval(minutes * 60) }
                return SleepSample(stage, start: start, end: start + TimeInterval(minutes * 60), app: "watch", source: source)
            }
            let inBed = SleepSample(.inBed, start: bed, end: start + 10 * 60, app: "watch", source: source)
            return stages + [inBed] + (day == -3 ? [SleepSample(.asleep, start: moment(day, 14), end: moment(day, 14.7), app: "ring", source: "Oura")] : [])
        })
    }
}
#endif
