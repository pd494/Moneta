import ArgumentParser
import Foundation
import Moneta

private let weekOrdinals = 1...53

private func weekdayEntries(_ text: String) throws -> [String] {
    var entries: [String] = []
    for part in text.split(separator: ",") {
        let given = part.trimmingCharacters(in: .whitespaces)
        let entry = given.uppercased()
        let ordinal = entry.dropLast(2)
        let validOrdinal = ordinal.isEmpty || Int(ordinal).map { weekOrdinals.contains(abs($0)) } == true
        guard weekdayCodes.contains(String(entry.suffix(2))), validOrdinal else {
            throw ValidationError("--on has \"\(given)\". Use a day code such as MO, or an ordinal and a code such as -1FR.")
        }
        entries.append(entry)
    }
    return entries
}

struct RepeatFields: ParsableArguments {
    @Option(name: .customLong("repeat"), help: "Make a series: daily, weekdays, weekly, monthly, monthly-weekday, monthly-last-weekday, yearly, or an RRULE line such as RRULE:FREQ=WEEKLY;BYDAY=MO,WE. none stops it.")
    var text: String?
    @Option(help: "Repeat every N days, weeks, months or years.") var every: Int?
    @Option(help: "Days of a weekly series, for example MO,WE.") var on: String?
    @Option(help: "Last day of the series.") var until: String?
    @Option(help: "Number of events in the series.") var count: Int?

    var given: Bool { text != nil || every != nil || on != nil || until != nil || count != nil }

    func apply(to edit: inout EventEdit, start: Date, in zone: TimeZone) async throws {
        if let every, every < 1 { throw ValidationError("--every needs a number of 1 or more.") }
        if count != nil, until != nil { throw ValidationError("Use --count or --until, not both.") }
        edit.every = every
        edit.days = try on.map(weekdayEntries)
        edit.count = count
        if let until {
            let calendar = Calendar.gregorian(zone)
            let lastDay = calendar.startOfDay(for: try await date(until, in: zone))
            edit.until = calendar.adding(days: 1, to: lastDay)
        }
        guard let text else { return }
        if text == "none" {
            edit.recurrence = []
        } else if text.hasPrefix("RRULE:") {
            edit.recurrence = [text]
        } else if let preset = RepeatPreset(rawValue: text) {
            let calendar = Calendar.gregorian(zone)
            if preset == .monthlyLastWeekday, calendar.component(.day, from: start) + 7 <= calendar.range(of: .day, in: .month, for: start)!.count {
                throw ValidationError("monthly-last-weekday needs a start in the last 7 days of its month. Google offers \"last weekday\" only there.")
            }
            edit.recurrence = [preset.rule(starting: start, in: zone)]
        } else {
            throw ValidationError("Unknown repeat \"\(text)\".")
        }
    }
}
