import ArgumentParser
import Foundation
import Moneta

struct Todos: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage todos.",
        subcommands: [List.self, Show.self, Add.self, Edit.self, Done.self, Undone.self, Schedule.self, Unschedule.self, Duplicate.self, Reorder.self, Delete.self, Unlock.self]
    )

    struct Unlock: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Read encrypted todos on this computer with the recovery code from the app's Settings.")

        func run() async throws {
            print("Recovery code: ", terminator: "")
            guard let code = readLine() else { throw ValidationError("Type the recovery code.") }
            try await moneta.todos.unlock(with: code)
        }
    }

    struct List: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Option(help: "A list name or id.") var list = "inbox"
        @Flag(help: "Show the todos due today in every list, instead of one list.") var today = false

        func run() async throws {
            let zone = try await moneta.calendars.timeZone()
            let todos = try await today ? moneta.todos.dueToday(in: zone) : moneta.todos.all(in: list)
            let groups = Dictionary(grouping: todos) { $0.group(in: zone) }
            var lines: [String] = []
            for group in TodoGroup.allCases {
                guard let members = groups[group] else { continue }
                lines.append(group.rawValue)
                for todo in members {
                    lines.append("  \(todo.line(in: zone))")
                }
            }
            try out.emit(todos, lines)
        }
    }

    struct Show: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show a todo and its calendar blocks.")
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            let zone = try await moneta.calendars.timeZone()
            let todo = try await moneta.todos.todo(id)
            let blocks = try await moneta.timeBlocking.blocks(of: [todo])
            try out.emit(Shown(todo: todo, blocks: blocks), [todo.line(in: zone)] + blocks.map { "block\t\($0.calendar!)\t\($0.blockLine(in: zone))" })
        }

        struct Shown: Encodable {
            let todo: Todo
            let blocks: [Event]
        }
    }

    struct Schedule: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Put a todo on the calendar, or move its block. A new block is as long as the estimate, or 30 minutes.")
        @OptionGroup var out: Output
        @OptionGroup var block: BlockFields
        @Argument var id: String

        func run() async throws {
            try await block.schedule(try await moneta.todos.todo(id), out)
        }
    }

    struct Unschedule: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete the calendar blocks of a todo.")
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            try await moneta.timeBlocking.unblock([try await moneta.todos.todo(id)])
            try out.emit(["unscheduled": id], ["unscheduled \(id)"])
        }
    }

    struct Add: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            discussion: "Example: moneta todos add \"call Sam thursday 2pm for 30m every week @work !high\"")
        @OptionGroup var out: Output
        @OptionGroup var fields: TodoFields
        @Argument(help: "One line with the title, a date or time, \"for 30m\", a repeat such as \"daily\", \"every weekday\", \"every monday\", \"every 2 weeks\", \"every other week\" or \"every month on the 1st\", \"@list\" and \"!low|medium|high\".")
        var text: String

        func run() async throws {
            let zone = try await moneta.calendars.timeZone()
            var todo = try await Todo(parsing: text, lists: try await moneta.todos.lists(), in: zone)
            try await fields.apply(to: &todo, in: zone)
            if !out.json { print(textLine("parsed\t\(todo.line(in: zone))")) }
            let added = try await moneta.todos.add(todo)
            try out.emit(added, ["added\t\(added.line(in: zone))"])
        }
    }

    struct Edit: AsyncParsableCommand {
        @OptionGroup var out: Output
        @OptionGroup var fields: TodoFields
        @Argument var id: String
        @Option var title: String?
        @Option(help: "Fields to remove: due, deadline, estimate, priority, repeat, parent.") var clear: [Field] = []

        enum Field: String, ExpressibleByArgument {
            case due, deadline, estimate, priority, `repeat`, parent
        }

        func run() async throws {
            let zone = try await moneta.calendars.timeZone()
            let edited = try await moneta.todos.edit(id) { todo in
                if let title { todo.title = title }
                try await fields.apply(to: &todo, in: zone)
                for field in clear {
                    switch field {
                    case .due: todo.due = nil
                    case .deadline: todo.deadline = nil
                    case .estimate: todo.estimateMinutes = nil
                    case .priority: todo.priority = nil
                    case .repeat: todo.repeat = nil
                    case .parent: todo.parentId = nil
                    }
                }
            }
            try out.emit(edited, ["edited\t\(edited.line(in: zone))"])
        }
    }

    struct Done: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument(help: "A repeating todo moves to its next due date and stays open.") var id: String

        func run() async throws {
            let zone = try await moneta.calendars.timeZone()
            let done = try await moneta.todos.complete(id, in: zone)
            try out.emit(done, ["done\t\(done.line(in: zone))"])
        }
    }

    struct Undone: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            let zone = try await moneta.calendars.timeZone()
            let undone = try await moneta.todos.edit(id) { $0.completedAt = nil }
            try out.emit(undone, ["undone\t\(undone.line(in: zone))"])
        }
    }

    struct Duplicate: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            let zone = try await moneta.calendars.timeZone()
            let copy = try await moneta.todos.duplicate(id)
            try out.emit(copy, ["duplicated\t\(copy.line(in: zone))"])
        }
    }

    struct Reorder: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String
        @Option(help: "Place after this todo. Leave out to place first.") var after: String?

        func run() async throws {
            try await moneta.todos.reorder(id, after: after)
            try out.emit(["reordered": id], ["reordered \(id)"])
        }
    }

    struct Delete: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            try await moneta.todos.delete(id)
            try out.emit(["deleted": id], ["deleted \(id)"])
        }
    }
}

struct BlockFields: ParsableArguments {
    @Option(help: "Start time, for example \"tomorrow 3pm\". With --all-day, a day.") var at: String
    @Option(help: "Calendar of the block. Default: where the block is, or your primary calendar.") var calendar: String?
    @Flag(help: "Make an all-day block.") var allDay = false
    @Option(help: "Zone of --at. Default: your Google zone.") var timeZone: TimeZone?

    func schedule(_ todo: Todo, _ out: Output) async throws {
        let zone = try await chosenOrGoogleZone(timeZone)
        var edit = EventEdit()
        edit.start = try await date(at, in: zone)
        edit.allDay = allDay
        edit.startZone = zone
        let event = try await moneta.timeBlocking.block(todo, in: calendar, edit)
        try out.emit(event, ["scheduled " + event.blockLine(in: zone)])
    }
}

struct TodoFields: ParsableArguments {
    @Option var notes: String?
    @Option(help: "A list name or id.") var list: String?
    @Option(help: "A date or time, such as \"friday\" or \"tomorrow 5pm\".") var due: String?
    @Option(help: "A date or time.") var deadline: String?
    @Option(help: "Minutes, from 1 to 1440.") var estimate: Int?
    @Option(help: "low, medium or high.") var priority: Priority?
    @Option(help: "day, weekday, week, month or year.") var `repeat`: Repeat?
    @Option(help: "The id of the todo this is a subtodo of.") var parent: String?

    func apply(to todo: inout Todo, in zone: TimeZone) async throws {
        if let notes { todo.notes = notes }
        if let list {
            todo.move(to: try await moneta.todos.list(list).id)
        }
        if let due { todo.due = try await Due(parsing: due, in: zone) }
        if let deadline { todo.deadline = try await Due(parsing: deadline, in: zone) }
        if let estimate { todo.estimateMinutes = estimate }
        if let priority { todo.priority = priority }
        if let `repeat` { todo.repeat = `repeat` }
        if let parent {
            let parent = try await moneta.todos.todo(parent)
            todo.parentId = parent.id
            todo.listId = parent.listId
        }
    }
}

struct Lists: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage todo lists.",
        subcommands: [List.self, Add.self, Rename.self, Reorder.self, Delete.self]
    )

    struct List: AsyncParsableCommand {
        @OptionGroup var out: Output

        func run() async throws {
            let lists = try await moneta.todos.lists()
            try out.emit(lists, lists.map(\.line))
        }
    }

    struct Add: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var name: String

        func run() async throws {
            let list = try await moneta.todos.addList(name: name)
            try out.emit(list, ["added\t\(list.line)"])
        }
    }

    struct Rename: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String
        @Argument var name: String

        func run() async throws {
            let list = try await moneta.todos.renameList(id, to: name)
            try out.emit(list, ["renamed\t\(list.line)"])
        }
    }

    struct Reorder: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String
        @Option(help: "Place after this list. Leave out to place first.") var after: String?

        func run() async throws {
            try await moneta.todos.reorderList(id, after: after)
            try out.emit(["reordered": id], ["reordered \(id)"])
        }
    }

    struct Delete: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete a list and its todos.")
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            try await moneta.todos.deleteList(id)
            try out.emit(["deleted": id], ["deleted \(id)"])
        }
    }
}

extension Priority: ExpressibleByArgument {}

extension Repeat: ExpressibleByArgument {}

extension TodoList {
    var line: String { "\(id)\t\(name)" }
}

extension Event {
    func blockLine(in zone: TimeZone) -> String {
        done ? line(in: zone) + "\tdone" : line(in: zone)
    }
}

extension Todo {
    func line(in zone: TimeZone) -> String {
        var columns = [id, completedAt == nil ? "[ ]" : "[x]", title, "list=\(listId)"]
        if let parentId { columns.append("parent=\(parentId)") }
        if let due { columns.append("due=\(due.text(in: zone))") }
        if let deadline { columns.append("deadline=\(deadline.text(in: zone))") }
        if let estimateMinutes { columns.append("estimate=\(estimateMinutes)m") }
        if let priority { columns.append("priority=\(priority.rawValue)") }
        if let `repeat` { columns.append("repeat=\(`repeat`.rule)") }
        if let source { columns.append("issue=\(source.ref)") }
        if let notes, !notes.isEmpty { columns.append("notes=\(notes)") }
        return columns.joined(separator: "\t")
    }
}
