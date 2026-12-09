import ArgumentParser
import Foundation
import MonetaCore

struct Calendars: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List, create, edit, share and delete calendars.",
        subcommands: [
            List.self, Create.self, Edit.self, Delete.self, Clear.self, Subscribe.self, Unsubscribe.self,
            Transfer.self, Share.self, Unshare.self, ACL.self,
        ],
        defaultSubcommand: List.self
    )

    struct List: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions

        func run() async throws {
            try await global.output.calendars(global.open().currentCalendars())
        }
    }

    struct Create: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var name: String
        @Option(help: "IANA time zone such as Europe/Zurich. Default: this Mac's zone.") var tz: String?
        @Option(name: .customLong("description")) var notes: String?
        @Option var location: String?

        func run() async throws {
            let moneta = try await global.open()
            let known = Set(await moneta.currentCalendars().map(\.id))
            let draft = try CalendarDraft(name: name, timeZone: zone(tz) ?? .current, notes: notes, location: location)
            let receipt = try await moneta.send(.calendar(.create(draft)))
            let created = await moneta.currentCalendars().first { !known.contains($0.id) }
            global.output.calendarReceipt(receipt, "created", created)
        }
    }

    struct Edit: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var calendar: String
        @Option var name: String?
        @Option(name: .customLong("description")) var notes: String?
        @Option var tz: String?
        @Option var location: String?
        @Option(help: "Hex color such as #0088aa. Only you see it.") var color: CalendarColor?
        @Flag(inversion: .prefixedNo, help: "Hide the calendar from your list.") var hidden: Bool?
        @Flag(inversion: .prefixedNo, help: "Show the calendar in your view.") var selected: Bool?
        @Option(name: .customLong("default-alert"), help: "<minutes>:<popup|email>. Repeat to replace the set.")
        var defaultAlerts: [String] = []
        @Option(help: "Repeat to replace the set.") var notify: [CalendarNotice] = []

        func run() async throws {
            let moneta = try await global.open()
            let id = try await moneta.calendar(named: calendar).id
            let zone = try zone(tz)
            let reminders = try defaultAlerts.map(reminder)
            let receipt = try await moneta.send(.calendar(.edit(id) { [name, notes, location, color, hidden, selected, notify] entry in
                if let name { entry.name = name }
                if let notes { entry.notes = notes }
                if let zone { entry.timeZone = zone }
                if let location { entry.location = location }
                if let color { entry.color = color }
                if let hidden { entry.isHidden = hidden }
                if let selected { entry.isSelected = selected }
                if !reminders.isEmpty { entry.defaultReminders = reminders }
                if !notify.isEmpty { entry.notifications = Set(notify) }
            }))
            global.output.calendarReceipt(receipt, "edited", await moneta.currentCalendars().first { $0.id == id })
        }

        private func reminder(_ text: String) throws -> Reminder {
            let parts = text.split(separator: ":").map(String.init)
            guard parts.count == 2, let minutes = Int(parts[0]), let method = Reminder.Method(rawValue: parts[1]) else {
                throw ValidationError("\(text) is not <minutes>:<popup|email>.")
            }
            return try Reminder(method, minutesBefore: minutes)
        }
    }

    struct Delete: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete a secondary calendar you own.")

        @OptionGroup var global: GlobalOptions
        @Argument var calendar: String

        func run() async throws {
            let moneta = try await global.open()
            let id = try await moneta.calendar(named: calendar).id
            global.output.calendarReceipt(try await moneta.send(.calendar(.delete(id))), "deleted", nil)
        }
    }

    struct Clear: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove every event from your primary calendar.")

        @OptionGroup var global: GlobalOptions
        @Argument var calendar: String?

        func run() async throws {
            let moneta = try await global.open()
            let id = try await moneta.calendar(named: calendar).id
            global.output.calendarReceipt(try await moneta.send(.calendar(.clear(id))), "cleared", nil)
        }
    }

    struct Subscribe: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument(help: "The calendar id, such as an email address.") var id: String

        func run() async throws {
            let moneta = try await global.open()
            let account = try await moneta.calendar(named: nil).id.account
            let target = CalendarID(account: account, remote: id)
            let receipt = try await moneta.send(.calendar(.subscribe(target)))
            global.output.calendarReceipt(receipt, "subscribed", await moneta.currentCalendars().first { $0.id == target })
        }
    }

    struct Unsubscribe: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var calendar: String

        func run() async throws {
            let moneta = try await global.open()
            let id = try await moneta.calendar(named: calendar).id
            global.output.calendarReceipt(try await moneta.send(.calendar(.unsubscribe(id))), "unsubscribed", nil)
        }
    }

    struct Transfer: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Give ownership of a calendar to another user.")

        @OptionGroup var global: GlobalOptions
        @Argument var calendar: String
        @Option var to: EmailAddress

        func run() async throws {
            let moneta = try await global.open()
            let id = try await moneta.calendar(named: calendar).id
            let receipt = try await moneta.send(.calendar(.transfer(id, to: to)))
            global.output.calendarReceipt(receipt, "transferred to \(to)", await moneta.currentCalendars().first { $0.id == id })
        }
    }

    struct Share: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Give a user, group, domain or the public access to a calendar.")

        @OptionGroup var global: GlobalOptions
        @Argument var calendar: String
        @Option(help: "a@x.com, group:g@x.com, domain:x.com or public.") var with: AclScope
        @Option(help: "freeBusyReader, reader, writer or owner.") var role: AccessRole

        func run() async throws {
            let moneta = try await global.open()
            let id = try await moneta.calendar(named: calendar).id
            global.output.calendarReceipt(try await moneta.send(.calendar(.share(id, with, role: role))), "shared", nil)
        }
    }

    struct Unshare: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var calendar: String
        @Option var with: AclScope

        func run() async throws {
            let moneta = try await global.open()
            let id = try await moneta.calendar(named: calendar).id
            global.output.calendarReceipt(try await moneta.send(.calendar(.unshare(id, with))), "unshared", nil)
        }
    }

    struct ACL: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List who can access a calendar.")

        @OptionGroup var global: GlobalOptions
        @Argument var calendar: String

        func run() async throws {
            let moneta = try await global.open()
            let id = try await moneta.calendar(named: calendar).id
            global.output.rules(try await moneta.sharing(of: id))
        }
    }
}

private func zone(_ identifier: String?) throws -> TimeZone? {
    guard let identifier else { return nil }
    guard let zone = TimeZone(identifier: identifier) else { throw ValidationError("\(identifier) is not a time zone such as Europe/Zurich.") }
    return zone
}

extension Moneta {
    func currentCalendars() async -> [CalendarEntry] {
        await calendars().first { _ in true } ?? []
    }
}

extension AccessRole: ExpressibleByArgument {}
extension AclScope: ExpressibleByArgument {}
extension CalendarColor: ExpressibleByArgument {}
extension CalendarNotice: ExpressibleByArgument {}
