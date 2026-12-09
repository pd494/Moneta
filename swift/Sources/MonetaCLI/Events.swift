import ArgumentParser
import Foundation
import MonetaCore

struct Events: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Create, list, show, edit, delete and undo events.",
        subcommands: [
            Create.self, List.self, Show.self, Instances.self, Edit.self, Respond.self, Join.self, Delete.self, Undo.self,
            Move.self, Copy.self, Duplicate.self, Import.self, Export.self,
        ]
    )

    struct Create: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var title: String
        @Option(help: "When: fri 1pm, tomorrow, YYYY-MM-DD or an ISO 8601 instant.") var start: String
        @Option var end: String?
        @Option(name: .customLong("for"), help: "Length such as 45m or 1h30m.") var length: String?
        @Flag var allDay = false
        @Option var days = 1
        @Option var cal: String?
        @Option var location: String?
        @Option var notes: String?
        @OptionGroup var details: EventDetailOptions
        @Option(name: .customLong("repeat"), help: "daily, weekdays, weekly, monthly, yearly or an RRULE.") var repeatRule: String?

        func validate() throws {
            guard [end != nil, length != nil, allDay].filter({ $0 }).count == 1 else {
                throw ValidationError("Give exactly one of --end, --for or --all-day.")
            }
        }

        func run() async throws {
            let moneta = try await global.open()
            var draft = try await EventDraft(calendar: moneta.calendar(named: cal).id, title: title, time: time())
            draft.location = location
            draft.notes = notes
            try details.resolve().apply(to: &draft)
            draft.recurrence = try repeatRule.map { try Repeat.recurrence($0, first: draft.time) }
            try await global.output.receipt(moneta.send(.event(.create(draft))), "created", moneta)
        }

        private func time() throws -> EventTime {
            if allDay {
                let first = try When.argument(start).civilDay
                return .allDay(try DayRange(first: first, endExclusive: first.adding(days: days)))
            }
            let from = try When.argument(start).startInstant
            let to = try end.map { try When.argument($0).startInstant } ?? from.addingTimeInterval(Length.seconds(length ?? ""))
            return .timed(try TimedRange(start: from, end: to, zone: .current))
        }
    }

    struct List: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Option(help: "First day or instant. Default: today.") var from: String?
        @Option(help: "Last day (inclusive) or instant. Default: a week after --from.") var to: String?

        func run() async throws {
            let start = try from.map { try When.argument($0).startInstant } ?? Calendar.current.startOfDay(for: .now)
            let end = try to.map { try When.argument($0).rangeEndInstant } ?? start.addingTimeInterval(7 * 86_400)
            guard end > start else { throw ValidationError("--to must be after --from.") }
            let moneta = try await global.open()
            let agenda = await moneta.agenda(in: DateInterval(start: start, end: end)).first { _ in true }
            global.output.list(agenda?.occurrences ?? [])
        }
    }

    struct Show: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var id: EventID

        func run() async throws {
            try await global.output.show(global.open().occurrence(id))
        }
    }

    struct Edit: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument(help: "<id>, or <id>@<date or ISO start> for one occurrence of a repeating event.") var ref: OccurrenceRef
        @Option(help: "For a repeating event: this, following or all.") var scope: ScopeOption?
        @Option var title: String?
        @Option(help: "When: fri 1pm, tomorrow, YYYY-MM-DD or an ISO 8601 instant.") var start: String?
        @Option var end: String?
        @Option var location: String?
        @Option var notes: String?
        @Option(name: .customLong("remove-guest"), help: "Remove a guest. Repeatable.") var removedGuests: [EmailAddress] = []
        @OptionGroup var details: EventDetailOptions

        func run() async throws {
            let moneta = try await global.open()
            let (target, current) = try await moneta.target(ref, scope: scope)
            let time = try retimed(current.event.time)
            let resolved = try details.resolve(against: current.event, removingGuests: removedGuests)
            let receipt = try await moneta.send(.event(.edit(target) { [title, location, notes] event in
                resolved.apply(to: &event)
                if let title { event.title = title }
                if let time { event.time = time }
                if let location { event.location = location }
                if let notes { event.notes = notes }
            }))
            await global.output.receipt(receipt, "edited", moneta, target.singleEvent)
        }

        private func retimed(_ time: EventTime) throws -> EventTime? {
            guard start != nil || end != nil else { return nil }
            switch time {
            case .timed(let range):
                let from = try start.map { try When.argument($0).startInstant } ?? range.start
                let to = try end.map { try When.argument($0).startInstant } ?? from.addingTimeInterval(range.end.timeIntervalSince(range.start))
                return .timed(try TimedRange(start: from, end: to, startZone: range.startZone, endZone: range.endZone))
            case .allDay(let days):
                let first = try start.map { try When.argument($0).civilDay } ?? days.first
                let last = try end.map { try When.argument($0).civilDay } ?? first.adding(days: days.dayCount - 1)
                return .allDay(try DayRange(first: first, endExclusive: last.adding(days: 1)))
            }
        }
    }

    struct Delete: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument(help: "<id>, or <id>@<date or ISO start> for one occurrence of a repeating event.") var ref: OccurrenceRef
        @Option(help: "For a repeating event: this, following or all.") var scope: ScopeOption?

        func run() async throws {
            let moneta = try await global.open()
            let (target, _) = try await moneta.target(ref, scope: scope)
            try await global.output.receipt(moneta.send(.event(.delete(target))), "deleted", moneta, target.singleEvent)
        }
    }

    struct Undo: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var receipt: ReceiptID

        func run() async throws {
            let moneta = try await global.open()
            try await global.output.receipt(moneta.send(.undo(receipt)), "undid \(receipt)", moneta)
        }
    }
}
