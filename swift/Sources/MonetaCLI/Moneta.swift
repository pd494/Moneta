import ArgumentParser
import Foundation
import Moneta

@main
struct Root: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "moneta",
        subcommands: [Auth.self, Accounts.self, Calendars.self, Colors.self, Settings.self, FreeBusyCommand.self, Events.self, Contacts.self, FindTime.self, Issues.self, Todos.self, Lists.self, Agenda.self, CaptureCommand.self]
    )

    static func main() async {
        do {
            var command = try parseAsRoot()
            if let zoned = command as? any Zoned { NSTimeZone.default = try await moneta.timeZone(zoned.timeZone) }
            if var command = command as? any AsyncParsableCommand {
                try await command.run()
            } else {
                try command.run()
            }
        } catch {
            exit(withError: error)
        }
    }
}

protocol Zoned: SendableMetatype {
    var timeZone: TimeZone? { get }
}

extension Zoned {
    var timeZone: TimeZone? { nil }
}

func date(_ text: String, in zone: TimeZone) throws -> Date {
    if let date = try? Date(text, strategy: .iso8601) { return date }
    NSTimeZone.default = zone
    let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
    let range = NSRange(text.startIndex..., in: text)
    guard let match = detector.firstMatch(in: text, range: range), match.range == range, let date = match.date else {
        throw ValidationError("Cannot read \"\(text)\" as a date.")
    }
    if match.value(forKey: "timeIsSignificant") as? Bool != false { return date }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar.startOfDay(for: date)
}

extension Role: ExpressibleByArgument {}
extension Scope: ExpressibleByArgument {}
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
extension Event.WorkingLocation.Place: ExpressibleByArgument {}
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
