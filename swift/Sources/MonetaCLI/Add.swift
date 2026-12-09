import ArgumentParser
import Foundation
import MonetaCore

struct Add: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Create an event or a todo from one line of text.",
        discussion: "Example: moneta add \"lunch with sam fri 1pm 45m @work\""
    )

    @OptionGroup var global: GlobalOptions
    @Argument(help: "What to add, with an optional time, length, @calendar, at place, with email, +meet or every ... rule.") var text: String
    @Flag(help: "Print what the text means without sending it.") var dryRun = false
    @Option(help: "Calendar to use when the text has no @calendar. Default: primary.") var cal: String?

    func run() async throws {
        let moneta = try await global.open()
        let entries = await moneta.calendars().first { _ in true } ?? []
        let fallback = try await defaultCalendar(moneta)
        let hints = entries.map { CalendarHint(id: $0.id, name: $0.name, isDefault: $0.id == fallback?.id) }
        let add = QuickAddParser.parse(text, now: .now, zone: .current, calendars: hints, defaultLength: .seconds(3600))
        guard let command = add.command else {
            throw ValidationError(add.title.isEmpty ? "Nothing to add: the text has no title." : "No calendar to add the event to.")
        }
        let calendar = entries.first { $0.id == (add.calendar?.id ?? fallback?.id) }
        let report = QuickAddReport(add: add, calendar: calendar, today: try When.argument("today").civilDay)
        switch (add.kind, dryRun) {
        case (_, true):
            await global.output.quickAdd(report, outcome: .dryRun, moneta)
        case (.todo, false):
            await global.output.quickAdd(report, outcome: .todosUnavailable, moneta)
        case (.event, false):
            try await global.output.quickAdd(report, outcome: .sent(moneta.send(command)), moneta)
        }
    }

    private func defaultCalendar(_ moneta: Moneta) async throws -> CalendarEntry? {
        if let cal { return try await moneta.calendar(named: cal) }
        return try? await moneta.calendar(named: nil)
    }
}
