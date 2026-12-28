import Moneta
import SwiftUI

enum HealthEntry: Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable { case workouts, sleep }

    case workout(Workout), sleep(Sleep)

    var id: String {
        switch self {
        case .workout(let workout): workout.id
        case .sleep(let sleep): "sleep-\(sleep.start.timeIntervalSinceReferenceDate)"
        }
    }

    var kind: Kind {
        switch self {
        case .workout: .workouts
        case .sleep: .sleep
        }
    }

    var asSleep: Sleep? { if case .sleep(let sleep) = self { sleep } else { nil } }

    var tone: Tone {
        switch self {
        case .workout: Tone(hex: "#2FB5A0")
        case .sleep: Tone(hex: "#7A8BC9")
        }
    }

    var start: Date {
        switch self {
        case .workout(let workout): workout.start
        case .sleep(let sleep): sleep.start
        }
    }

    var end: Date {
        switch self {
        case .workout(let workout): workout.end
        case .sleep(let sleep): sleep.end
        }
    }

    var source: String {
        switch self {
        case .workout(let workout): workout.source
        case .sleep(let sleep): sleep.source
        }
    }

    var title: String {
        switch self {
        case .workout(let workout): workout.name ?? "Workout"
        case .sleep(let sleep): sleep.onlyInBed ? "In bed" : sleep.isNap(in: .current) ? "Nap" : "Sleep"
        }
    }

    var length: TimeInterval {
        switch self {
        case .workout(let workout): workout.active
        case .sleep(let sleep): sleep.onlyInBed ? sleep.end.timeIntervalSince(sleep.start) : sleep.asleep
        }
    }

    var distance: String? {
        guard case .workout(let workout) = self, let meters = workout.meters, meters > 0 else { return nil }
        let distance = Measurement(value: meters, unit: UnitLength.meters)
        if workout.name == "Swim" { return distance.formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0)))) }
        return distance.formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    func ends(on day: Date) -> Bool { Calendar.current.isDate(end - 1, inSameDayAs: day) }

    var row: CalendarEvent {
        CalendarEvent(id: id, title: title, start: start, end: end, tone: tone, detail: distance ?? Self.short(length), fromHealth: true)
    }

    static func short(_ length: TimeInterval) -> String { CalendarEvent.duration(minutes: minutes(length)) }

    static func minutes(_ length: TimeInterval) -> Int { Int((length / 60).rounded()) }
}
