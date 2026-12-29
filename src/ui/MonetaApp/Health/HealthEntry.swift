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

    private static let symbols: [String: String] = [
        "Run": "figure.run", "Walk": "figure.walk", "Hike": "figure.hiking", "Ride": "figure.outdoor.cycle", "Swim": "figure.pool.swim",
        "Strength": "figure.strengthtraining.traditional", "Core": "figure.core.training", "Intervals": "figure.highintensity.intervaltraining",
        "Cross training": "figure.cross.training", "Cardio": "figure.mixed.cardio", "Elliptical": "figure.elliptical", "Row": "figure.indoor.rowing",
        "Stairs": "figure.stairs", "Step": "figure.step.training", "Jump rope": "figure.jumprope", "Yoga": "figure.yoga", "Pilates": "figure.pilates",
        "Barre": "figure.barre", "Stretching": "figure.flexibility", "Cooldown": "figure.cooldown", "Recovery": "figure.rolling",
        "Mind and body": "figure.mind.and.body", "Tai chi": "figure.taichi", "Dance": "figure.dance", "Boxing": "figure.boxing",
        "Kickboxing": "figure.kickboxing", "Martial arts": "figure.martial.arts", "Wrestling": "figure.wrestling", "Fencing": "figure.fencing",
        "Climbing": "figure.climbing", "Gymnastics": "figure.gymnastics", "Track and field": "figure.track.and.field", "Tennis": "figure.tennis",
        "Table tennis": "figure.table.tennis", "Badminton": "figure.badminton", "Squash": "figure.squash", "Racquetball": "figure.racquetball",
        "Pickleball": "figure.pickleball", "Basketball": "figure.basketball", "Soccer": "figure.outdoor.soccer", "Football": "figure.american.football",
        "Australian football": "figure.australian.football", "Rugby": "figure.rugby", "Baseball": "figure.baseball", "Softball": "figure.softball",
        "Cricket": "figure.cricket", "Volleyball": "figure.volleyball", "Handball": "figure.handball", "Hockey": "figure.hockey",
        "Lacrosse": "figure.lacrosse", "Golf": "figure.golf", "Bowling": "figure.bowling", "Disc sports": "figure.disc.sports",
        "Archery": "figure.archery", "Skiing": "figure.skiing.downhill", "Cross-country skiing": "figure.skiing.crosscountry",
        "Snowboarding": "figure.snowboarding", "Snow sports": "figure.skiing.downhill", "Skating": "figure.ice.skating", "Surfing": "figure.surfing",
        "Paddling": "figure.outdoor.rowing", "Sailing": "figure.sailing", "Water fitness": "figure.water.fitness", "Water polo": "figure.waterpolo",
        "Water sports": "figure.water.fitness", "Dive": "figure.open.water.swim", "Horse riding": "figure.equestrian.sports",
        "Fishing": "figure.fishing", "Hunting": "figure.hunting", "Play": "figure.play", "Fitness game": "figure.play", "Wheelchair push": "figure.roll",
    ]

    var symbol: String {
        switch self {
        case .workout(let workout): workout.name.flatMap { Self.symbols[$0] } ?? "figure.mixed.cardio"
        case .sleep: "bed.double.fill"
        }
    }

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
        CalendarEvent(id: id, title: title, start: start, end: end, tone: tone, detail: detail, fromHealth: true)
    }

    var detail: String { distance ?? Self.short(length) }

    static func short(_ length: TimeInterval) -> String { CalendarEvent.duration(minutes: minutes(length)) }

    static func minutes(_ length: TimeInterval) -> Int { Int((length / 60).rounded()) }
}
