import ArgumentParser
import Foundation
import Moneta

struct InsightsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "insights", abstract: "Hours in meetings, focus time, colors and people, like Google Calendar's time insights. Default: this week, the primary calendar, like Google.")
    @OptionGroup var out: Output
    @Option var calendar: [String] = ["primary"]
    @Option(help: "Default: this week's start, or 7 days before --to.") var from: String?
    @Option(help: "Default: this week's end, or 7 days after --from.") var to: String?
    @Option var timeZone: TimeZone?

    func run() async throws {
        let zone = try await chosenOrGoogleZone(timeZone)
        var start: Date?
        var end: Date?
        if let from { start = try await date(from, in: zone) }
        if let to { end = try await date(to, in: zone) }
        let result = try await moneta.insights.report(in: calendar, from: start, to: end, zone: zone)
        try out.emit(result, result.lines)
    }
}
