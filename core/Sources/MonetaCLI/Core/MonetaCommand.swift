import ArgumentParser
import DataDetection
import Foundation
import Moneta

@main
struct Root: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "moneta",
        subcommands: [Auth.self, Accounts.self, Calendars.self, Colors.self, Settings.self, FreeBusyCommand.self, Events.self, Contacts.self, FindTime.self, Issues.self, Todos.self, Lists.self, Agenda.self, InsightsCommand.self, CaptureCommand.self]
    )
}

func chosenOrGoogleZone(_ chosen: TimeZone?) async throws -> TimeZone {
    if let chosen { return chosen }
    return try await moneta.calendars.timeZone()
}

func date(_ text: String, in zone: TimeZone, now: Date = .now) async throws -> Date {
    let parsed = try await parseDate(text, in: zone, now: now)
    guard parsed.allDay else { return parsed.date }
    return Calendar.gregorian(zone).startOfDay(for: parsed.date)
}

func endDate(_ text: String, in zone: TimeZone, now: Date = .now) async throws -> Date {
    let parsed = try await parseDate(text, in: zone, now: now)
    guard parsed.allDay else { return parsed.date }
    let calendar = Calendar.gregorian(zone)
    return calendar.adding(days: 1, to: calendar.startOfDay(for: parsed.date))
}

private func parseDate(_ text: String, in zone: TimeZone, now: Date) async throws -> (date: Date, allDay: Bool) {
    var options = DataDetector.Options()
    options.documentDate = now
    options.documentTimeZone = zone
    for await match in text.dataDetectorMatches(.calendarEvent, options: options) {
        guard match.range == text.startIndex..<text.endIndex, case .calendarEvent(let event) = match.details, let start = event.startDate else { continue }
        return (start, event.allDay)
    }
    do {
        return (try Date(text, strategy: .iso8601), false)
    } catch {
        throw ValidationError("Cannot read \"\(text)\" as a date.")
    }
}

extension Role: ExpressibleByArgument {}
extension Scope: ExpressibleByArgument {}
extension Notify: ExpressibleByArgument {}
extension AgendaView: ExpressibleByArgument {}
extension AccountKind: ExpressibleByArgument {}
extension Issue.Filter: ExpressibleByArgument {}
extension Issue.Reference: ExpressibleByArgument {}
extension AclRule.Scope: ExpressibleByArgument {}
extension Reminder: ExpressibleByArgument {}
extension Weekday: ExpressibleByArgument {}
extension Hours: ExpressibleByArgument {}
extension CalendarNotification.Kind: ExpressibleByArgument {}
extension TimeZone: @retroactive ExpressibleByArgument {
    public init?(argument: String) { self.init(identifier: argument) }
}

extension Event.Visibility: ExpressibleByArgument {}
extension Event.AutoDecline: ExpressibleByArgument {}
extension Event.ChatStatus: ExpressibleByArgument {}
extension Event.Kind: ExpressibleByArgument {}
extension Event.WorkingPlace: ExpressibleByArgument {}
extension Event.Availability: EnumerableFlag {}
extension Event.Response: EnumerableFlag {
    package static func name(for value: Self) -> NameSpecification {
        switch value {
        case .accepted: .customLong("accept")
        case .declined: .customLong("decline")
        default: .long
        }
    }
}
