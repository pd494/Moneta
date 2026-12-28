import ArgumentParser
import Foundation
import Moneta

struct CalendarArgument: ParsableArguments {
    @Argument(help: "The calendar id, or primary.") var id: String

    func validate() throws {
        if id.isEmpty { throw ValidationError("The calendar id is empty.") }
    }
}

struct Calendars: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage calendars.",
        subcommands: [
            List.self, Show.self, Create.self, Edit.self, Delete.self, Clear.self,
            Subscribe.self, Unsubscribe.self, Share.self, Unshare.self, Sharing.self,
        ]
    )

    struct List: AsyncParsableCommand {
        @OptionGroup var out: Output

        func run() async throws {
            let calendars = try await moneta.calendars.list()
            try out.emit(calendars, calendars.map(\.line))
        }
    }

    struct Show: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var target: CalendarArgument

        func run() async throws {
            let entry = try await moneta.calendars.calendar(target.id)
            try out.emit(entry, entry.details)
        }
    }

    struct Create: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var name: String
        @Option(name: .customLong("description")) var about: String?
        @Option var timeZone: String?

        func run() async throws {
            let calendar = try await moneta.calendars.create(name: name, description: about, timeZone: timeZone)
            try out.emit(calendar, ["created \(calendar.line)"])
        }
    }

    struct Edit: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var target: CalendarArgument
        @Option var name: String?
        @Option(name: .customLong("description")) var about: String?
        @Option var timeZone: String?
        @Option var colorId: String?
        @Option(help: "Custom background color, such as #16a765.") var backgroundColor: String?
        @Option(help: "Custom text color, such as #ffffff.") var foregroundColor: String?
        @Flag(inversion: .prefixedNo) var hidden: Bool?
        @Flag(inversion: .prefixedNo) var selected: Bool?
        @Option(help: "A default reminder as popup:MINUTES or email:MINUTES. Repeat to set several.") var reminder: [Reminder] = []
        @Flag(help: "Remove all default reminders.") var noReminders = false
        @Option(help: "An email notification type. Repeat to set several.") var notify: [CalendarNotification.Kind] = []
        @Flag(help: "Remove all notifications.") var noNotifications = false

        func run() async throws {
            let reminders = noReminders ? [] : reminder.isEmpty ? nil : reminder
            let notifications = noNotifications ? [] : notify.isEmpty ? nil : notify
            let entry = try await moneta.calendars.edit(
                target.id, name: name, description: about, timeZone: timeZone, colorID: colorId, backgroundColor: backgroundColor,
                foregroundColor: foregroundColor, hidden: hidden, selected: selected, reminders: reminders, notifications: notifications)
            try out.emit(entry, ["edited"] + entry.details)
        }
    }

    struct Delete: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var target: CalendarArgument

        func run() async throws {
            try await moneta.calendars.delete(target.id)
            try out.emit(["deleted": target.id], ["deleted \(target.id)"])
        }
    }

    struct Clear: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete every event on the primary calendar.")
        @OptionGroup var out: Output
        @Flag(help: "Confirm that every event on the primary calendar is deleted.") var yes = false

        func validate() throws {
            if !yes { throw ValidationError("This deletes every event on the primary calendar. Pass --yes to confirm.") }
        }

        func run() async throws {
            try await moneta.calendars.clearPrimary()
            try out.emit(["cleared": "primary"], ["cleared primary"])
        }
    }

    struct Subscribe: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var target: CalendarArgument

        func run() async throws {
            let entry = try await moneta.calendars.subscribe(target.id)
            try out.emit(entry, ["subscribed \(entry.line)"])
        }
    }

    struct Unsubscribe: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var target: CalendarArgument

        func run() async throws {
            try await moneta.calendars.unsubscribe(target.id)
            try out.emit(["unsubscribed": target.id], ["unsubscribed \(target.id)"])
        }
    }

    struct Sharing: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var target: CalendarArgument

        func run() async throws {
            let rules = try await moneta.calendars.sharing(target.id)
            try out.emit(rules, rules.map(\.line))
        }
    }

    struct Share: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var target: CalendarArgument
        @Argument(help: "An email, user:EMAIL, group:EMAIL, domain:NAME or default.") var who: AclRule.Scope
        @Option var role: Role = .reader

        func run() async throws {
            let rule = try await moneta.calendars.share(target.id, with: who, as: role)
            try out.emit(rule, [rule.line])
        }
    }

    struct Unshare: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var target: CalendarArgument
        @Argument var who: AclRule.Scope

        func run() async throws {
            try await moneta.calendars.unshare(target.id, from: who)
            try out.emit(["unshared": target.id], ["unshared \(target.id)\t\(who.ruleID)"])
        }
    }
}

struct Colors: AsyncParsableCommand {
    @OptionGroup var out: Output

    func run() async throws {
        let colors = try await moneta.calendars.colors()
        try out.emit(colors, colors.lines)
    }
}

struct Settings: AsyncParsableCommand {
    @OptionGroup var out: Output

    func run() async throws {
        let settings = try await moneta.calendars.settings()
        try out.emit(settings, settings.map { "\($0.id)\t\($0.value)" })
    }
}

private let defaultWindowDays = 7

struct Window: ParsableArguments {
    @Option(help: "A date or phrase, read in --time-zone. Defaults to now.") var from: String?
    @Option(help: "Defaults to 7 days after --from.") var to: String?
    @Option(help: "Defaults to your Google time zone setting.") var timeZone: TimeZone?

    func resolve() async throws -> (zone: TimeZone, start: Date, end: Date) {
        let zone = try await chosenOrGoogleZone(timeZone)
        var start = Date.now
        if let from { start = try await date(from, in: zone) }
        var end = Calendar.gregorian(zone).adding(days: defaultWindowDays, to: start)
        if let to { end = try await endDate(to, in: zone) }
        return (zone, start, end)
    }
}

struct FreeBusyCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "freebusy")
    @OptionGroup var out: Output
    @Argument var calendars: [String]
    @OptionGroup var window: Window

    func run() async throws {
        let (zone, start, end) = try await window.resolve()
        let busy = try await moneta.findTime.freeBusy(of: calendars, from: start, to: end)
        try out.emit(busy, busy.lines(in: zone))
    }
}

struct FindTime: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "findtime", abstract: "List the times when every calendar is free, earliest first.")
    @OptionGroup var out: Output
    @Argument(help: "Calendar ids or emails.") var calendars: [String]
    @Option(help: "The meeting length in minutes.") var length: Int
    @OptionGroup var window: Window
    @Option(help: "Working hours in --time-zone, such as 08:30-18:00. An end before the start runs past midnight. Defaults to 09:00-17:00.") var hours: Hours?
    @Option(help: "A day to use, such as mon. Repeat it for more days.") var days: [Weekday] = [.monday, .tuesday, .wednesday, .thursday, .friday]

    func validate() throws {
        if length <= 0 { throw ValidationError("The length must be more than 0 minutes.") }
    }

    func run() async throws {
        let (zone, start, end) = try await window.resolve()
        let times = try await moneta.findTime.slots(of: calendars, from: start, to: end, length: length, hours: hours ?? .workday, days: Set(days), in: zone)
        try out.emit(times, times.lines(in: zone))
    }
}
