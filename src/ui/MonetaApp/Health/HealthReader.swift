import HealthKit
import Moneta

struct HealthReader: Sendable {
    private static let distances = [
        HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling), HKQuantityType(.distanceSwimming), HKQuantityType(.distanceWheelchair),
        HKQuantityType(.distanceDownhillSnowSports), HKQuantityType(.distanceCrossCountrySkiing), HKQuantityType(.distanceRowing),
        HKQuantityType(.distancePaddleSports), HKQuantityType(.distanceSkatingSports),
    ]
    private static let sleepAnalysis = HKCategoryType(.sleepAnalysis)
    private static let energy = HKQuantityType(.activeEnergyBurned)
    private static let heartRate = HKQuantityType(.heartRate)

    static var available: Bool { HKHealthStore.isHealthDataAvailable() }

    private let store = HKHealthStore()

    private static func sample(_ kind: HealthEntry.Kind) -> HKSampleType {
        switch kind {
        case .workouts: .workoutType()
        case .sleep: sleepAnalysis
        }
    }

    func ask(for kind: HealthEntry.Kind) async throws {
        let details: [HKObjectType] = kind == .workouts ? Self.distances + [Self.energy, Self.heartRate] : []
        try await store.requestAuthorization(toShare: [], read: Set(details + [Self.sample(kind)]))
    }

    func watch(_ kind: HealthEntry.Kind, changed: @escaping @Sendable (_ failed: Bool) -> Void) -> HKObserverQuery {
        let query = HKObserverQuery(sampleType: Self.sample(kind), predicate: nil) { _, done, error in
            changed(error != nil)
            done()
        }
        store.execute(query)
        return query
    }

    func stop(_ query: HKObserverQuery) { store.stop(query) }

    @concurrent func workouts(in interval: DateInterval) async throws -> [Workout] {
        let query = HKSampleQueryDescriptor(predicates: [.workout(Self.within(interval))], sortDescriptors: [SortDescriptor(\.startDate)])
        return Workout.withoutCopies(try await query.result(for: store).map(Self.workout))
    }

    @concurrent func sleep(in interval: DateInterval) async throws -> [Sleep] {
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: Self.sleepAnalysis, predicate: Self.within(interval))], sortDescriptors: [SortDescriptor(\.startDate)])
        return Sleep.sessions(from: try await query.result(for: store).compactMap(Self.sleep))
    }

    private static func within(_ interval: DateInterval) -> NSPredicate {
        HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
    }

    private static func workout(_ workout: HKWorkout) -> Workout {
        func total(_ type: HKQuantityType, _ unit: HKUnit) -> Double? { workout.statistics(for: type)?.sumQuantity()?.doubleValue(for: unit) }
        let app = workout.sourceRevision.source
        return Workout(
            id: workout.uuid.uuidString, name: workout.workoutActivityType.name, start: workout.startDate, end: workout.endDate, active: workout.duration,
            meters: distances.lazy.compactMap { total($0, .meter()) }.first, calories: total(energy, .kilocalorie()),
            heartRate: workout.statistics(for: heartRate)?.averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())),
            app: app.bundleIdentifier, source: app.name)
    }

    private static func sleep(_ sample: HKCategorySample) -> SleepSample? {
        let stage: SleepSample.Stage
        switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
        case .inBed: stage = .inBed
        case .awake: stage = .awake
        case .asleepREM: stage = .rem
        case .asleepCore: stage = .core
        case .asleepDeep: stage = .deep
        case .asleepUnspecified: stage = .asleep
        default: return nil
        }
        let app = sample.sourceRevision.source
        return SleepSample(stage, start: sample.startDate, end: sample.endDate, app: app.bundleIdentifier, source: app.name)
    }
}

extension HKWorkoutActivityType {
    var name: String? {
        switch self {
        case .running: "Run"
        case .walking: "Walk"
        case .hiking: "Hike"
        case .cycling, .handCycling: "Ride"
        case .swimming: "Swim"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength"
        case .coreTraining: "Core"
        case .highIntensityIntervalTraining: "Intervals"
        case .crossTraining: "Cross training"
        case .mixedCardio: "Cardio"
        case .elliptical: "Elliptical"
        case .rowing: "Row"
        case .stairClimbing, .stairs: "Stairs"
        case .stepTraining: "Step"
        case .jumpRope: "Jump rope"
        case .yoga: "Yoga"
        case .pilates: "Pilates"
        case .barre: "Barre"
        case .flexibility: "Stretching"
        case .cooldown: "Cooldown"
        case .preparationAndRecovery: "Recovery"
        case .mindAndBody: "Mind and body"
        case .taiChi: "Tai chi"
        case .cardioDance, .socialDance: "Dance"
        case .boxing: "Boxing"
        case .kickboxing: "Kickboxing"
        case .martialArts: "Martial arts"
        case .wrestling: "Wrestling"
        case .fencing: "Fencing"
        case .climbing: "Climbing"
        case .gymnastics: "Gymnastics"
        case .trackAndField: "Track and field"
        case .tennis: "Tennis"
        case .tableTennis: "Table tennis"
        case .badminton: "Badminton"
        case .squash: "Squash"
        case .racquetball: "Racquetball"
        case .pickleball: "Pickleball"
        case .basketball: "Basketball"
        case .soccer: "Soccer"
        case .americanFootball: "Football"
        case .australianFootball: "Australian football"
        case .rugby: "Rugby"
        case .baseball: "Baseball"
        case .softball: "Softball"
        case .cricket: "Cricket"
        case .volleyball: "Volleyball"
        case .handball: "Handball"
        case .hockey: "Hockey"
        case .lacrosse: "Lacrosse"
        case .golf: "Golf"
        case .bowling: "Bowling"
        case .discSports: "Disc sports"
        case .archery: "Archery"
        case .downhillSkiing: "Skiing"
        case .crossCountrySkiing: "Cross-country skiing"
        case .snowboarding: "Snowboarding"
        case .snowSports: "Snow sports"
        case .skatingSports: "Skating"
        case .surfingSports: "Surfing"
        case .paddleSports: "Paddling"
        case .sailing: "Sailing"
        case .waterFitness: "Water fitness"
        case .waterPolo: "Water polo"
        case .waterSports: "Water sports"
        case .underwaterDiving: "Dive"
        case .equestrianSports: "Horse riding"
        case .fishing: "Fishing"
        case .hunting: "Hunting"
        case .play: "Play"
        case .fitnessGaming: "Fitness game"
        case .wheelchairWalkPace, .wheelchairRunPace: "Wheelchair push"
        case .swimBikeRun: "Triathlon"
        default: nil
        }
    }
}
