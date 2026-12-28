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
        let zone = try await chosenOrGoogleZone(timeZone)
        let calendar = try await moneta.calendars.weekCalendar(in: zone)

        func show() async throws {
            var anchor = Date.now
            if let day { anchor = try await date(day, in: zone) }
            let days = try await moneta.agenda.days(view, around: anchor, in: calendar, showDeclined: showDeclined)
            try out.emit(days, days.flatMap { $0.lines(in: zone) })
            fflush(stdout)
        }

        guard watch else { return try await show() }
        try await moneta.liveUpdates.watch({ _ in try await show() }, onRetry: reportRetry)
    }
}

private func reportRetry(_ error: any Error, wait: Duration) {
    FileHandle.standardError.write(Data("moneta: \(error.localizedDescription) (retrying in \(wait.components.seconds)s)\n".utf8))
}
