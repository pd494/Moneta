import ArgumentParser
import Foundation
import MonetaCore

struct WindowOptions: ParsableArguments {
    @Option(help: "First day or instant. Default: today.") var from: String?
    @Option(help: "Last day (inclusive) or instant. Default: a week after --from.") var to: String?

    func interval() throws -> DateInterval {
        let start = try from.map { try When.argument($0).startInstant } ?? Calendar.current.startOfDay(for: .now)
        let end = try to.map { try When.argument($0).rangeEndInstant } ?? start.addingTimeInterval(7 * 86_400)
        guard end > start else { throw ValidationError("--to must be after --from.") }
        return DateInterval(start: start, end: end)
    }
}
