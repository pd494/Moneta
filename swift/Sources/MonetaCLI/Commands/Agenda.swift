import ArgumentParser
import Foundation
import Moneta

struct Agenda: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show events by day, like Google Calendar's views. Calendars: all selected.")
    @OptionGroup var out: Output
    @Argument var view: AgendaView = .week
    @Option(name: .customLong("date"), help: "A day in the window. Default: today.") var day: String?
    @Option(help: "Show days and times in this zone. Default: your Google zone.") var timeZone: TimeZone?
    @Flag(help: "Show events you declined.") var showDeclined = false
    @Flag(help: "Stay open and print the window again each time Google reports a change.") var watch = false

    func run() async throws {
        let zone = try await moneta.timeZone(timeZone)

        func show() async throws {
            let anchor = try day.map { try date($0, in: zone) } ?? .now
            let days = try await moneta.agenda(view, around: anchor, in: zone, showDeclined: showDeclined)
            try out.emit(days, days.flatMap { $0.lines(in: zone) })
            fflush(stdout)
        }

        if watch { try await moneta.watch { _ in try await show() } } else { try await show() }
    }
}
