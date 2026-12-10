import ArgumentParser
import Foundation
import Moneta

struct RepeatFields: ParsableArguments {
    @Option(
        name: .customLong("repeat"),
        help: "Make a series: daily, weekdays, weekly, monthly, monthly-weekday, yearly, or an RRULE line such as RRULE:FREQ=WEEKLY;BYDAY=MO,WE. none stops it.")
    var text: String?
    @Option(help: "Repeat every N days, weeks, months or years.") var every: Int?
    @Option(help: "Days of a weekly series, for example MO,WE.") var on: String?
    @Option(help: "Last day of the series.") var until: String?
    @Option(help: "Number of events in the series.") var count: Int?

    var given: Bool { text != nil || every != nil || on != nil || until != nil || count != nil }

    func apply(to edit: inout EventEdit, start: Date, in zone: TimeZone) throws {
        edit.every = every
        edit.days = on?.split(separator: ",").map(String.init)
        edit.count = count
        edit.until = try until.map { Calendar.gregorian(zone).adding(days: 1, to: try date($0, in: zone)) }
        guard let text else { return }
        if text == "none" {
            edit.recurrence = []
        } else if text.hasPrefix("RRULE:") {
            edit.recurrence = [text]
        } else {
            guard let frequency = RepeatPreset(rawValue: text) else { throw ValidationError("Unknown repeat \"\(text)\".") }
            edit.recurrence = [frequency.rule(starting: start, in: zone)]
        }
    }
}
