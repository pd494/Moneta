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
    @Option(help: "Add a guest.") var guest: [String] = []
    @Option(help: "Add an optional guest.") var optionalGuest: [String] = []
    @Option(help: "Remove a guest.") var removeGuest: [String] = []
    @Flag(inversion: .prefixedNo) var guestsCanModify: Bool?
    @Flag(inversion: .prefixedNo) var guestsCanInviteOthers: Bool?
    @Flag(inversion: .prefixedNo) var guestsCanSeeOtherGuests: Bool?
    @Flag(inversion: .prefixedNo, help: "Add or remove a Google Meet link.") var meet: Bool?
    @Option(help: "Attach a Drive file by URL.") var attach: [String] = []
    @Option(help: "Remove an attachment by URL.") var removeAttachment: [String] = []
    @Option(help: "A reminder such as popup:10 or email:60.") var reminder: [Reminder] = []
    @Flag(help: "Use the calendar's default reminders.") var defaultReminders = false
    @Flag(help: "Remove all reminders.") var noReminders = false
    @Option(help: "Email guests about the change: all, external or none.") var notify: Notify = .none
    @Option(help: "Event color 1 to 11. Empty clears it.") var color: String?
    @Option(help: "default, public, private or confidential.") var visibility: Event.Visibility?
    @Flag(help: "Show as busy or free.") var availability: Event.Availability?
    @Option(help: "declineNone, declineAllConflictingInvitations or declineOnlyNewConflictingInvitations.") var autoDecline: Event.AutoDecline?
    @Option(help: "Message for declined invitations.") var declineMessage: String?
    @Option(help: "Focus time chat status: available or doNotDisturb.") var chatStatus: Event.ChatStatus?
    @Option(help: "Working location: homeOffice, officeLocation or customLocation.") var workingLocation: Event.WorkingLocation.Place?
    @Option(help: "Label of an office or custom working location.") var workingLabel: String?

    func edit(start: String?, title: String? = nil, in zone: TimeZone) throws -> EventEdit {
        var edit = EventEdit()
        edit.title = title
        edit.location = location
        edit.description = about
        edit.length = length
        edit.allDay = allDay
        edit.keepEnd = keepEnd
        edit.startZone = timeZone
        edit.endZone = endTimeZone ?? timeZone
        edit.guests = guest
        edit.optionalGuests = optionalGuest
        edit.removeGuests = removeGuest
        edit.guestsCanModify = guestsCanModify
        edit.guestsCanInviteOthers = guestsCanInviteOthers
        edit.guestsCanSeeOtherGuests = guestsCanSeeOtherGuests
        edit.meet = meet
        edit.notify = notify
        edit.attachments = attach
        edit.removeAttachments = removeAttachment
        if defaultReminders {
            edit.reminders = Event.Reminders(useDefault: true)
        } else if noReminders || !reminder.isEmpty {
            edit.reminders = Event.Reminders(useDefault: false, overrides: reminder)
        }
        edit.colorId = color
        edit.visibility = visibility
        edit.availability = availability
        edit.autoDecline = autoDecline
        edit.declineMessage = declineMessage
        edit.chatStatus = chatStatus
        edit.workingLocation = workingLocation
        edit.workingLabel = workingLabel
        edit.start = try start.map { try date($0, in: zone) }
        edit.end = try end.map { try date($0, in: endTimeZone ?? zone) }
        return edit
    }
}

struct Events: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage events.",
        subcommands: [List.self, Search.self, Show.self, Create.self, Add.self, Edit.self, Respond.self, Link.self, Delete.self, Restore.self, Duplicate.self, Import.self, Export.self]
    )

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List events in a window. Default calendars: all selected.")
        @OptionGroup var out: Output
        @Option var calendar: [String] = []
        @Option(help: "Default: now.") var from: String?
        @Option(help: "Default: 7 days after --from.") var to: String?
        @Option(help: "Show times in this zone, and read --from and --to in it. Default: your Google zone.") var timeZone: TimeZone?
        @Flag(help: "Show events you declined.") var showDeclined = false
        @Flag(help: "Show deleted events, to find an id for restore.") var deleted = false

        func run() async throws {
            let zone = try await moneta.timeZone(timeZone)
            let start = try from.map { try date($0, in: zone) } ?? .now
            let end = try to.map { try date($0, in: zone) } ?? Calendar.gregorian(zone).adding(days: 7, to: start)
            var events = try await moneta.events(in: calendar, from: start, to: end, deleted: deleted, showDeclined: showDeclined)
            if deleted { events.removeAll { $0.status != "cancelled" } }
            try out.emit(events, events.map { $0.line(in: zone) })
        }
    }

    struct Search: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var query: String?
        @Option var calendar: [String] = []
        @Option var from: String?
        @Option var to: String?
        @Option var timeZone: TimeZone?
        @Option(help: "Keep events with a guest or organizer whose email or name contains this.") var who: String?
        @Option(name: .customLong("where"), help: "Keep events whose location contains this.") var place: String?
        @Option(help: "Drop events whose title, description or location contains this.") var without: String?
        @Flag(help: "Show events you declined.") var showDeclined = false

        func run() async throws {
            let zone = try await moneta.timeZone(timeZone)
            let start = try from.map { try date($0, in: zone) }
            let end = try to.map { try date($0, in: zone) }
            let found = try await moneta.events(in: calendar, from: start, to: end, matching: query, showDeclined: showDeclined)
            let events = found.filter(EventFilter(who: who, place: place, without: without).matches)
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
        @Option(help: "default, birthday, focusTime, outOfOffice or workingLocation.") var type: Event.Kind?

        func run() async throws {
            let zone = try await moneta.timeZone(fields.timeZone)
            var edit = try fields.edit(start: start, title: title, in: zone)
            try repeats.apply(to: &edit, start: edit.start!, in: zone)
            edit.kind = type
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
            let zone = try await moneta.timeZone(fields.timeZone)
            let event = try await moneta.quickAdd(text, in: calendar, try fields.edit(start: start, in: zone))
            try out.emit(event, ["added " + event.line(in: zone)])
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
        @Option(help: "Move the event to this calendar. A repeating event needs --scope all.") var moveTo: String?
        @Option(help: "For a repeating event: this, following or all.") var scope: Scope = .this

        func run() async throws {
            let zone = try await moneta.timeZone(fields.timeZone)
            var edit = try fields.edit(start: start, title: title, in: zone)
            edit.calendar = moveTo
            if repeats.given {
                let instance = try await moneta.event(id, in: calendar)
                let seriesZone = fields.timeZone ?? instance.start.zone ?? zone
                try repeats.apply(to: &edit, start: edit.start ?? instance.start.instant(in: seriesZone), in: seriesZone)
            }
            let event = try await moneta.editEvent(id, in: calendar, scope: scope, edit)
            try out.emit(event, ["edited " + event.line(in: zone)])
        }
    }

    struct Respond: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Answer an invitation for yourself.")
        @OptionGroup var out: Output
        @Argument var id: String
        @Option var calendar: String
        @Flag var response: Event.Response
        @Option var comment: String?
        @Option(help: "For a repeating invite: this, following or all.") var scope: Scope = .this
        @Option(help: "Email the organizer: all, external or none.") var notify: Notify = .none

        func run() async throws {
            let event = try await moneta.respond(to: id, in: calendar, scope: scope, response, comment: comment, notify: notify)
            try out.emit(event, ["responded " + event.line(in: try await moneta.timeZone())])
        }
    }

    struct Link: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print the video link (Meet, Zoom or Teams) alone.")
        @Argument var id: String
        @Option var calendar: String

        func run() async throws {
            print(textLine(try await moneta.meetLink(of: id, in: calendar)))
        }
    }

    struct Delete: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String
        @Option var calendar: String
        @Option(help: "For a repeating event: this, following or all.") var scope: Scope = .this
        @Option(help: "Email guests about the cancellation: all, external or none.") var notify: Notify = .none

        func run() async throws {
            try await moneta.deleteEvent(id, in: calendar, scope: scope, notify: notify)
            try out.emit(["deleted": id], ["deleted \(id)"])
        }
    }

    struct Restore: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Bring back a deleted event. Find its id with list --deleted.")
        @OptionGroup var out: Output
        @Argument var id: String
        @Option var calendar: String

        func run() async throws {
            let event = try await moneta.restoreEvent(id, in: calendar)
            try out.emit(event, ["restored " + event.line(in: try await moneta.timeZone())])
        }
    }

    struct Duplicate: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Copy an event, to the same calendar or to --to.")
        @OptionGroup var out: Output
        @Argument var id: String
        @Option var calendar: String
        @Option(help: "Copy to this calendar. Default: the same calendar.") var to: String?
        @Option(help: "Email guests about the new event: all, external or none.") var notify: Notify = .none

        func run() async throws {
            let event = try await moneta.duplicateEvent(id, in: calendar, to: to, notify: notify)
            try out.emit(event, ["duplicated " + event.line(in: try await moneta.timeZone())])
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
