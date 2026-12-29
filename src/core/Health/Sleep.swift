import Foundation

public struct SleepSample: Sendable {
    public enum Stage: Hashable, Sendable { case awake, rem, core, deep, asleep, inBed }

    let stage: Stage
    let start, end: Date
    let app: String
    let source: String

    public init(_ stage: Stage, start: Date, end: Date, app: String, source: String) {
        (self.stage, self.start, self.end, self.app, self.source) = (stage, start, end, app, source)
    }
}

public struct Sleep: Hashable, Sendable {
    public struct Span: Hashable, Sendable {
        public let stage: SleepSample.Stage
        public let start, end: Date
    }

    private static let longestBreak: TimeInterval = 3600
    private static let shortest: TimeInterval = 600
    private static let longestNap: TimeInterval = 3 * 3600
    private static let stagesWorth = 2.0
    private static let napHours = 9..<20

    public let spans: [Span]
    public let source: String

    public var start: Date { spans[0].start }
    public let end: Date
    public let asleep: TimeInterval
    public let inBed: TimeInterval?
    public var hasStages: Bool { spans.contains { [.rem, .core, .deep].contains($0.stage) } }
    public var onlyInBed: Bool { asleep == 0 }

    private init?(_ samples: [SleepSample], beds: [SleepSample] = []) {
        let asleep = samples.filter { ![.awake, .inBed].contains($0.stage) }
        let bounding = asleep.isEmpty ? samples.filter { $0.stage == .inBed } : asleep
        guard let first = bounding.map(\.start).min(), let last = bounding.map(\.end).max(), last.timeIntervalSince(first) >= Self.shortest else { return nil }
        spans = samples.compactMap { sample in
            guard sample.stage != .inBed || asleep.isEmpty, sample.start < last, sample.end > first else { return nil }
            return Span(stage: sample.stage, start: max(sample.start, first), end: min(sample.end, last))
        }
        end = last
        source = samples[0].source
        let around = beds.filter { $0.start < last && $0.end > first }
        inBed = around.isEmpty ? nil : around.map(\.end).reduce(last, max).timeIntervalSince(around.map(\.start).reduce(first, min))
        var counted = Date.distantPast
        self.asleep = asleep.reduce(0) { total, sample in
            defer { counted = max(counted, sample.end) }
            return total + max(0, sample.end.timeIntervalSince(max(sample.start, counted)))
        }
    }

    public func time(in stage: SleepSample.Stage) -> TimeInterval {
        spans.reduce(0) { $0 + ($1.stage == stage ? $1.end.timeIntervalSince($1.start) : 0) }
    }

    public func isNap(in calendar: Calendar) -> Bool {
        !onlyInBed && asleep < Self.longestNap && Self.napHours.contains(calendar.component(.hour, from: start))
    }

    public static func sessions(from samples: [SleepSample]) -> [Sleep] {
        let found = Dictionary(grouping: samples.filter { $0.end > $0.start }, by: \.app).values.flatMap { samples in
            let (inBed, measured) = (samples.filter { $0.stage == .inBed }, samples.filter { $0.stage != .inBed })
            return split(measured).compactMap { Sleep($0, beds: inBed) } + split(inBed).compactMap { Sleep($0) }
        }
        var kept: [Sleep] = []
        for sleep in found.sorted(by: { $0.isBetter(than: $1) }) where !kept.contains(where: { $0.start < sleep.end && sleep.start < $0.end }) {
            kept.append(sleep)
        }
        return kept.sorted { $0.start < $1.start }
    }

    private func isBetter(than other: Sleep) -> Bool {
        (worth, end.timeIntervalSince(start), other.source) > (other.worth, other.end.timeIntervalSince(other.start), source)
    }

    private var worth: TimeInterval { hasStages ? asleep * Self.stagesWorth : asleep }

    private static func split(_ samples: [SleepSample]) -> [[SleepSample]] {
        var sessions: [[SleepSample]] = []
        var end = Date.distantPast
        for sample in samples.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            if sample.start.timeIntervalSince(end) > longestBreak { sessions.append([]) }
            sessions[sessions.count - 1].append(sample)
            end = max(end, sample.end)
        }
        return sessions
    }
}
