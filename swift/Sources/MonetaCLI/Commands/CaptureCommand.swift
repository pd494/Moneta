import ArgumentParser
import Foundation
import Moneta

struct CaptureCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "capture",
        abstract: "Add an event or a todo from one line. A line with a time is an event. Other lines are todos.",
        discussion: "Example: moneta capture \"meeting with Sam thursday 2pm for 30m\""
    )
    @OptionGroup var out: Output
    @Argument(help: "One line with the title, a date or time, \"for 30m\", a repeat such as \"every week\" for a todo, \"@list\" and \"!low|medium|high\". Person names that match one contact become guests.")
    var text: String
    @Flag(help: "Make an event or a todo, whatever the line says.") var kind: Capture.Kind?
    @Option(help: "Calendar of an event. Default: your primary calendar.") var calendar = "primary"
    @Option(help: "Zone of the times in the line. Default: your Google zone.") var timeZone: TimeZone?
    @Flag(help: "Print the parsed fields and write nothing.") var dryRun = false

    func run() async throws {
        let zone = try await chosenOrGoogleZone(timeZone)
        let capture = try await moneta.capture(text, as: kind, in: zone)
        let lines = capture.lines(calendar: calendar, in: zone)
        if dryRun {
            try out.emit(capture, lines)
            return
        }
        if !out.json { lines.forEach { print(textLine("parsed\t\($0)")) } }
        switch capture.kind {
        case .event:
            let event = try await moneta.createEvent(in: calendar, capture.event(in: zone))
            try out.emit(event, ["added\t" + event.line(in: zone)])
        case .todo:
            let todo = try await moneta.addTodo(capture.todo)
            try out.emit(todo, ["added\t\(todo.line(in: zone))"])
        }
    }
}

extension Capture.Kind: EnumerableFlag {}

extension Capture {
    func lines(calendar: String, in zone: TimeZone) -> [String] {
        var lines = ["kind\t\(kind.rawValue)", "title\t\(todo.title)"]
        switch todo.due {
        case .at(let time)?: lines.append("start\t\(time.formatted(in: zone))\t\(zone.identifier)")
        case .day(let day)?: lines.append("day\t\(day.text)")
        case nil: break
        }
        if let minutes = todo.estimateMinutes { lines.append("length\t\(minutes)m") }
        if let rule = todo.repeat?.rule { lines.append("repeat\t\(rule)") }
        if kind == .event {
            lines.append("calendar\t\(calendar)")
            for guest in guests { lines.append("guest\t\(guest.email)\t\(guest.name ?? "-")") }
            for name in unmatched { lines.append("unmatched\t\(name)") }
        }
        let note = kind == .event ? "\tnot used by events" : ""
        if kind == .todo || todo.listId != "inbox" { lines.append("list\t\(todo.listId)" + note) }
        if let priority = todo.priority { lines.append("priority\t\(priority.rawValue)" + note) }
        return lines
    }
}
