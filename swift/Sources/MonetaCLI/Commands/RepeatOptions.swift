import ArgumentParser
import Foundation
import Moneta

struct RepeatFields: ParsableArguments {
    @Option(name: .customLong("repeat"), help: "Make a series: daily, weekdays, weekly, monthly, monthly-weekday, monthly-last-weekday, yearly, or an RRULE line such as RRULE:FREQ=WEEKLY;BYDAY=MO,WE. none stops it.")
    var text: String?
    @Option(help: "Repeat every N days, weeks, months or years.") var every: Int?
    @Option(help: "Days of a weekly series, for example MO,WE.") var on: String?
    @Option(help: "Last day of the series.") var until: String?
    @Option(help: "Number of events in the series.") var count: Int?

    var given: Bool { text != nil || every != nil || on != nil || until != nil || count != nil }

    func apply(to edit: inout EventEdit, start: Date, in zone: TimeZone) async throws {
        edit.every = every
        edit.days = on?.split(separator: ",").map(String.init)
        edit.count = count
        if let until { edit.until = Calendar.gregorian(zone).adding(days: 1, to: try await date(until, in: zone)) }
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
