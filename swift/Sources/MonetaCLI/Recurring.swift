import ArgumentParser
import Foundation
import MonetaCore

extension Events {
    struct Instances: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List the occurrences of a repeating event.")

        @OptionGroup var global: GlobalOptions
        @Argument var id: EventID
        @Option(help: "First day or instant. Default: today.") var from: String?
        @Option(help: "Last day (inclusive) or instant. Default: four weeks after --from.") var to: String?

        func run() async throws {
            let start = try from.map { try When.argument($0).startInstant } ?? Calendar.current.startOfDay(for: .now)
            let end = try to.map { try When.argument($0).rangeEndInstant } ?? start.addingTimeInterval(28 * 86_400)
            guard end > start else { throw ValidationError("--to must be after --from.") }
            let moneta = try await global.open()
            let agenda = await moneta.agenda(in: DateInterval(start: start, end: end)).first { _ in true }
            global.output.list((agenda?.occurrences ?? []).filter { $0.id.event == id })
        }
    }
}

struct OccurrenceRef: ExpressibleByArgument {
    enum Start {
        case day(CivilDate)
        case instant(Date)
    }

    let event: EventID
    let start: Start?

    init?(argument: String) {
        let parts = argument.split(separator: "@", maxSplits: 1).map(String.init)
        guard let event = parts.first.flatMap(EventID.init) else { return nil }
        self.event = event
        if parts.count == 1 {
            start = nil
        } else if let day = CivilDate(parts[1]) {
            start = .day(day)
        } else if let instant = try? Date(parts[1], strategy: .iso8601) {
            start = .instant(instant)
        } else {
            return nil
        }
    }
}

enum ScopeOption: String, ExpressibleByArgument, CaseIterable {
    case this, following, all

    var scope: EditScope {
        switch self {
        case .this: .this
        case .following: .thisAndFollowing
        case .all: .all
        }
    }
}

enum Repeat {
    private static let presets = [
        "daily": "FREQ=DAILY", "weekdays": "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR",
        "weekly": "FREQ=WEEKLY", "monthly": "FREQ=MONTHLY", "yearly": "FREQ=YEARLY",
    ]

    static func recurrence(_ text: String, first: EventTime) throws -> Recurrence {
        let rule = presets[text.lowercased()] ?? text
        do {
            return try RFC5545.parse([rule.uppercased().hasPrefix("RRULE:") ? rule : "RRULE:\(rule)"], start: first)
        } catch {
            throw ValidationError("\(text) is not a repeat rule. Use daily, weekdays, weekly, monthly, yearly or an RRULE such as FREQ=WEEKLY;BYDAY=TU,FR.")
        }
    }
}

extension Moneta {
    func target(_ ref: OccurrenceRef, scope: ScopeOption?) async throws -> (EventTarget, Occurrence) {
        let event = try await occurrence(ref.event)
        guard case .series = event.event.role else {
            guard ref.start == nil, scope == nil else { throw ValidationError("\(ref.event) does not repeat. Leave out @<start> and --scope.") }
            return (.event(ref.event), event)
        }
        guard let start = ref.start, let scope else {
            throw ValidationError(
                "\(ref.event) repeats. Name one occurrence as \(ref.event)@<date or ISO start> and add --scope this, following or all."
            )
        }
        let key = OccurrenceKey(series: ref.event, originalStart: start.original(in: event.event.time))
        guard let current = await self.event(key).first(where: { _ in true }) ?? nil else {
            throw ValidationError("\(ref.event) has no occurrence at \(OccurrenceID.instance(key).ref).")
        }
        return (.occurrence(key, scope.scope), current)
    }
}

extension OccurrenceRef.Start {
    func original(in first: EventTime) -> OriginalStart {
        switch (self, first) {
        case (.instant(let instant), _):
            return .instant(instant)
        case (.day(let day), .allDay):
            return .day(day)
        case (.day(let day), .timed(let range)):
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = range.startZone
            let clock = calendar.dateComponents([.hour, .minute, .second], from: range.start)
            let parts = DateComponents(year: day.year, month: day.month, day: day.day, hour: clock.hour, minute: clock.minute, second: clock.second)
            return .instant(calendar.date(from: parts) ?? range.start)
        }
    }
}

extension OccurrenceID {
    var event: EventID {
        switch self {
        case .event(let id): id
        case .instance(let key): key.series
        }
    }

    var ref: String {
        switch self {
        case .event(let id): id.description
        case .instance(let key):
            switch key.originalStart {
            case .day(let day): "\(key.series)@\(day)"
            case .instant(let instant): "\(key.series)@\(instant.ISO8601Format())"
            }
        }
    }
}

extension EventTarget {
    var singleEvent: EventID? {
        if case .event(let id) = self { id } else { nil }
    }
}
