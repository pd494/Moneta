import ArgumentParser
import Foundation
import MonetaCore

struct AgendaCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "agenda",
        abstract: "List events and the todos due, merged in time order.",
        discussion: "A day todo sits at the top of its day. A timed todo sits at its time. A block shows the todo it belongs to."
    )

    @OptionGroup var global: GlobalOptions
    @Argument(help: "today, tomorrow, week or a date. Default: today.") var window: String?
    @Option(help: "First day or instant.") var from: String?
    @Option(help: "Last day (inclusive) or instant.") var to: String?

    func validate() throws {
        guard window == nil || (from == nil && to == nil) else {
            throw ValidationError("Give a window or --from and --to, not both.")
        }
    }

    func run() async throws {
        let interval = try self.interval()
        let moneta = try await global.open()
        let agenda = await moneta.agenda(in: interval).first { _ in true }
        await global.output.agenda(agenda?.entries(in: .current) ?? [], lists: moneta.listNames())
    }

    private func interval() throws -> DateInterval {
        if from != nil || to != nil {
            let start = try from.map { try When.argument($0).startInstant } ?? Calendar.current.startOfDay(for: .now)
            let end = try to.map { try When.argument($0).rangeEndInstant } ?? start.addingTimeInterval(86_400)
            guard end > start else { throw ValidationError("--to must be after --from.") }
            return DateInterval(start: start, end: end)
        }
        let today = try When.argument("today").civilDay
        let (first, days) = switch window ?? "today" {
        case "today": (today, 1)
        case "tomorrow": (today.adding(days: 1), 1)
        case "week": (today, 7)
        case let text: (try When.argument(text).civilDay, 1)
        }
        return DateInterval(start: When.day(first).startInstant, end: When.day(first.adding(days: days)).startInstant)
    }
}

extension Output {
    func agenda(_ entries: [AgendaEntry], lists: [TodoListID: TodoList]) {
        if json { return emit(entries.map { AgendaEntryJSON($0, lists: lists) }) }
        print(entries.isEmpty ? "Nothing on the agenda." : entries.map { line($0, lists: lists) }.joined(separator: "\n"))
    }

    private func line(_ entry: AgendaEntry, lists: [TodoListID: TodoList]) -> String {
        switch entry {
        case .event(let occurrence):
            ([line(occurrence)] + [entry.blockOf.map { "block of \($0)" }].compactMap { $0 }).joined(separator: "  ")
        case .todo(let item):
            line(item, lists: lists)
        }
    }
}

private struct AgendaEntryJSON: Encodable {
    let kind: String
    let event: EventJSON?
    let todo: TodoJSON?
    let blockOf: String?

    init(_ entry: AgendaEntry, lists: [TodoListID: TodoList]) {
        blockOf = entry.blockOf?.rawValue
        switch entry {
        case .event(let occurrence): (kind, event, todo) = ("event", EventJSON(occurrence), nil)
        case .todo(let item): (kind, event, todo) = ("todo", nil, TodoJSON(item, lists: lists))
        }
    }
}
