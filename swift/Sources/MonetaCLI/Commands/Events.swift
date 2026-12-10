import ArgumentParser
import Foundation
import Moneta

struct EventFields: ParsableArguments {
    @Option(help: "End time. For an all-day event the end day is exclusive.") var end: String?
    @Option(help: "Length in minutes.") var length: Int?
    @Flag(inversion: .prefixedNo, help: "Make the event all-day or timed.") var allDay: Bool?
    @Flag(help: "Change only the start. The end stays where it is.") var keepEnd = false
    @Option var location: String?
    @Option(name: .customLong("description")) var about: String?
    @Option(help: "Zone of the event, and of the times you type. Default: your Google zone.") var timeZone: TimeZone?
    @Option(help: "Zone of the end, when it differs from the start.") var endTimeZone: TimeZone?

    func edit(start: String?, title: String? = nil) async throws -> EventEdit {
        var edit = EventEdit()
        edit.title = title
        edit.location = location
        edit.description = about
        edit.length = length
        edit.allDay = allDay
        edit.keepEnd = keepEnd
        edit.startZone = timeZone
        edit.endZone = endTimeZone ?? timeZone
        if start != nil || end != nil {
            let zone = try await moneta.timeZone(timeZone)
            edit.start = try start.map { try date($0, in: zone) }
            edit.end = try end.map { try date($0, in: endTimeZone ?? zone) }
        }
        return edit
    }
}

struct Events: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage events.",
        subcommands: [List.self, Search.self, Show.self, Create.self, Add.self, Edit.self, Delete.self, Import.self, Export.self]
    )

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List events in a window. Default calendars: all selected.")
        @OptionGroup var out: Output
        @Option var calendar: [String] = []
        @Option(help: "Default: now.") var from: String?
        @Option(help: "Default: 7 days after --from.") var to: String?
        @Option(help: "Show times in this zone, and read --from and --to in it. Default: your Google zone.") var timeZone: TimeZone?

        func run() async throws {
            let zone = try await moneta.timeZone(timeZone)
            let start = try from.map { try date($0, in: zone) } ?? .now
            let end = try to.map { try date($0, in: zone) } ?? Calendar.gregorian(zone).adding(days: 7, to: start)
            let events = try await moneta.events(in: self.calendar, from: start, to: end)
            try out.emit(events, events.map { $0.line(in: zone) })
        }
    }

    struct Search: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var query: String
        @Option var calendar: [String] = []
        @Option var from: String?
        @Option var to: String?
        @Option var timeZone: TimeZone?

        func run() async throws {
            let zone = try await moneta.timeZone(timeZone)
            let start = try from.map { try date($0, in: zone) }
            let end = try to.map { try date($0, in: zone) }
            let events = try await moneta.events(in: calendar, from: start, to: end, matching: query)
            try out.emit(events, events.map { $0.line(in: zone) })
        }
    }

    struct Show: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String
        @Option var calendar: String
        @Option var timeZone: TimeZone?

        func run() async throws {
            let event = try await moneta.event(id, in: calendar)
            let zone = try await moneta.timeZone(timeZone)
            try out.emit(event, event.lines(in: zone))
        }
    }

    struct Create: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var fields: EventFields
        @OptionGroup var repeats: RepeatFields
        @Argument var title: String
        @Option var calendar: String
        @Option(help: "Start time, for example \"2026-03-08 9am\" or \"tomorrow 1pm\". With --all-day, a day.") var start: String

        func run() async throws {
            let zone = try await moneta.timeZone(fields.timeZone)
            var edit = try await fields.edit(start: start, title: title)
            try repeats.apply(to: &edit, start: edit.start!, in: zone)
            let event = try await moneta.createEvent(in: calendar, edit)
            try out.emit(event, ["created " + event.line(in: zone)])
        }
    }

    struct Add: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Add an event from a sentence, using Google quick add.")
        @OptionGroup var out: Output
        @OptionGroup var fields: EventFields
        @Argument var text: String
        @Option var calendar: String
        @Option var start: String?

        func run() async throws {
            let edit = try await fields.edit(start: start)
            let event = try await moneta.quickAdd(text, in: calendar, edit)
            try out.emit(event, ["added " + event.line(in: try await moneta.timeZone(fields.timeZone))])
        }
    }

    struct Edit: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var fields: EventFields
        @OptionGroup var repeats: RepeatFields
        @Argument var id: String
        @Option var calendar: String
        @Option var title: String?
        @Option(help: "New start. The event keeps its length unless you pass --end, --length or --keep-end.") var start: String?
        @Option(help: "Move the event to this calendar.") var moveTo: String?
        @Option(help: "For a repeating event: this, following or all.") var scope: Scope = .this

        func run() async throws {
            var edit = try await fields.edit(start: start, title: title)
            edit.calendar = moveTo
            if repeats.given {
                let instance = try await moneta.event(id, in: calendar)
                let zone = try await moneta.timeZone(fields.timeZone ?? instance.start.zone)
                try repeats.apply(to: &edit, start: edit.start ?? instance.start.instant(in: zone), in: zone)
            }
            let event = try await moneta.editEvent(id, in: calendar, scope: scope, edit)
            try out.emit(event, ["edited " + event.line(in: try await moneta.timeZone(fields.timeZone))])
        }
    }

    struct Delete: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String
        @Option var calendar: String
        @Option(help: "For a repeating event: this, following or all.") var scope: Scope = .this

        func run() async throws {
            try await moneta.deleteEvent(id, in: calendar, scope: scope)
            try out.emit(["deleted": id], ["deleted \(id)"])
        }
    }

    struct Import: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Import events from an .ics file. The same UID updates the same event.")
        @OptionGroup var out: Output
        @Argument var file: String
        @Option var calendar: String

        func run() async throws {
            let events = try await moneta.importEvents(String(contentsOfFile: file, encoding: .utf8), into: calendar)
            let zone = try await moneta.timeZone()
            try out.emit(events, events.map { "imported " + $0.line(in: zone) })
        }
    }

    struct Export: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print a calendar as .ics.")
        @Option var calendar: String

        func run() async throws {
            print(formatICalendar(try await moneta.events(in: [calendar], deleted: true)), terminator: "")
        }
    }
}
