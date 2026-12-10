import ArgumentParser
import Foundation
import Moneta

struct Todos: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage todos.",
        subcommands: [List.self, Show.self, Add.self, Edit.self, Done.self, Undone.self, Schedule.self, Unschedule.self, Duplicate.self, Reorder.self, Delete.self]
    )

    struct List: AsyncParsableCommand, Zoned {
        @OptionGroup var out: Output
        @Option(help: "A list name or id.") var list = "inbox"
        @Flag(help: "Show the todos due today in every list, instead of one list.") var today = false

        func run() async throws {
            let todos = try await moneta.todos(in: today ? nil : list)
            let groups = Dictionary(grouping: todos) { $0.group() }
            var lines: [String] = []
            for group in TodoGroup.allCases {
                guard let members = groups[group] else { continue }
                lines.append(group.rawValue)
                for todo in members {
                    lines.append("  \(todo.line)")
                }
            }
            try out.emit(todos, lines)
        }
    }

    struct Show: AsyncParsableCommand, Zoned {
        static let configuration = CommandConfiguration(abstract: "Show a todo and its calendar blocks.")
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            let todo = try await moneta.todo(id)
            let blocks = try await moneta.blocks(todo)
            let zone = try await moneta.timeZone()
            try out.emit(Shown(todo: todo, blocks: blocks), [todo.line] + blocks.map { "block\t\($0.calendar!)\t\($0.line(in: zone))" })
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
            let event = try await moneta.block(try await moneta.todo(id), in: block.calendar, try await block.edit())
            try out.emit(event, ["scheduled " + event.line(in: try await moneta.timeZone(block.timeZone))])
        }
    }

    struct Unschedule: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete the calendar blocks of a todo.")
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            try await moneta.unblock(try await moneta.todo(id))
            try out.emit(["unscheduled": id], ["unscheduled \(id)"])
        }
    }

    struct Add: AsyncParsableCommand, Zoned {
        static let configuration = CommandConfiguration(
            discussion: "Example: moneta todos add \"meeting with Sam thursday 2pm for 30m every week @work !high\"")
        @OptionGroup var out: Output
        @OptionGroup var fields: TodoFields
        @Argument(help: "One line with the title, a date or time, \"for 30m\", a repeat such as \"daily\", \"every weekday\", \"every monday\", \"every 2 weeks\", \"every other week\" or \"every month on the 1st\", \"@list\" and \"!low|medium|high\".")
        var text: String

        func run() async throws {
            var todo = try Todo(parsing: text, lists: try await moneta.todoLists())
            try await fields.apply(to: &todo, using: moneta)
            if !out.json { print("parsed\t\(todo.line)") }
            let added = try await moneta.addTodo(todo)
            try out.emit(added, ["added\t\(added.line)"])
        }
    }

    struct Edit: AsyncParsableCommand, Zoned {
        @OptionGroup var out: Output
        @OptionGroup var fields: TodoFields
        @Argument var id: String
        @Option var title: String?
        @Option(help: "Fields to remove: due, deadline, estimate, priority, repeat, parent.") var clear: [Field] = []

        enum Field: String, ExpressibleByArgument {
            case due, deadline, estimate, priority, `repeat`, parent
        }

        func run() async throws {
            let edited = try await moneta.editTodo(id) { todo in
                if let title { todo.title = title }
                try await fields.apply(to: &todo, using: moneta)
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
            try out.emit(edited, ["edited\t\(edited.line)"])
        }
    }

    struct Done: AsyncParsableCommand, Zoned {
        @OptionGroup var out: Output
        @Argument(help: "A repeating todo moves to its next due date and stays open.") var id: String

        func run() async throws {
            let done = try await moneta.completeTodo(id)
            try out.emit(done, ["done\t\(done.line)"])
        }
    }

    struct Undone: AsyncParsableCommand, Zoned {
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            let undone = try await moneta.editTodo(id) { $0.completedAt = nil }
            try out.emit(undone, ["undone\t\(undone.line)"])
        }
    }

    struct Duplicate: AsyncParsableCommand, Zoned {
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            let copy = try await moneta.duplicateTodo(id)
            try out.emit(copy, ["duplicated\t\(copy.line)"])
        }
    }

    struct Reorder: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String
        @Option(help: "Place after this todo. Leave out to place first.") var after: String?

        func run() async throws {
            try await moneta.reorderTodo(id, after: after)
            try out.emit(["reordered": id], ["reordered \(id)"])
        }
    }

    struct Delete: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            try await moneta.deleteTodo(id)
            try out.emit(["deleted": id], ["deleted \(id)"])
        }
    }
}

struct BlockFields: ParsableArguments {
    @Option(help: "Start time, for example \"tomorrow 3pm\". With --all-day, a day.") var at: String
    @Option(help: "Calendar of the block. Default: where the block is, or your primary calendar.") var calendar: String?
    @Flag(help: "Make an all-day block.") var allDay = false
    @Option(help: "Zone of --at. Default: your Google zone.") var timeZone: TimeZone?

    func edit() async throws -> EventEdit {
        let zone = try await moneta.timeZone(timeZone)
        var edit = EventEdit()
        edit.start = try date(at, in: zone)
        edit.allDay = allDay
        edit.startZone = zone
        return edit
    }
}

struct TodoFields: ParsableArguments {
    @Option var notes: String?
    @Option(help: "A list name or id.") var list: String?
    @Option(help: "A date or time, such as \"friday\" or \"tomorrow 5pm\".") var due: String?
    @Option(help: "A date or time.") var deadline: String?
    @Option(help: "Minutes.") var estimate: Int?
    @Option(help: "low, medium or high.") var priority: Priority?
    @Option(help: "day, weekday, week, month or year.") var `repeat`: Repeat?
    @Option(help: "The id of the todo this is a subtodo of.") var parent: String?

    func apply(to todo: inout Todo, using moneta: Moneta) async throws {
        if let notes { todo.notes = notes }
        if let list {
            let id = try await moneta.todoList(list).id
            if id != todo.listId { todo.parentId = nil }
            todo.listId = id
        }
        if let due { todo.due = try Due(parsing: due) }
        if let deadline { todo.deadline = try Due(parsing: deadline) }
        if let estimate { todo.estimateMinutes = estimate }
        if let priority { todo.priority = priority }
        if let `repeat` { todo.repeat = `repeat` }
        if let parent {
            let parent = try await moneta.todo(parent)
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
            let lists = try await moneta.todoLists()
            try out.emit(lists, lists.map(\.line))
        }
    }

    struct Add: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var name: String

        func run() async throws {
            let list = try await moneta.addTodoList(name: name)
            try out.emit(list, ["added\t\(list.line)"])
        }
    }

    struct Rename: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String
        @Argument var name: String

        func run() async throws {
            let list = try await moneta.renameTodoList(id, to: name)
            try out.emit(list, ["renamed\t\(list.line)"])
        }
    }

    struct Reorder: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var id: String
        @Option(help: "Place after this list. Leave out to place first.") var after: String?

        func run() async throws {
            try await moneta.reorderTodoList(id, after: after)
            try out.emit(["reordered": id], ["reordered \(id)"])
        }
    }

    struct Delete: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete a list and its todos.")
        @OptionGroup var out: Output
        @Argument var id: String

        func run() async throws {
            try await moneta.deleteTodoList(id)
            try out.emit(["deleted": id], ["deleted \(id)"])
        }
    }
}

extension Priority: ExpressibleByArgument {}

extension Repeat: ExpressibleByArgument {}

extension TodoList {
    var line: String { "\(id)\t\(name)" }
}

extension Todo {
    var line: String {
        var columns = [id, completedAt == nil ? "[ ]" : "[x]", title, "list=\(listId)"]
        if let parentId { columns.append("parent=\(parentId)") }
        if let due { columns.append("due=\(due.text)") }
        if let deadline { columns.append("deadline=\(deadline.text)") }
        if let estimateMinutes { columns.append("estimate=\(estimateMinutes)m") }
        if let priority { columns.append("priority=\(priority.rawValue)") }
        if let `repeat` { columns.append("repeat=\(`repeat`.rule)") }
        if let source { columns.append("issue=\(source.ref)") }
        if let notes, !notes.isEmpty { columns.append("notes=\(notes)") }
        return columns.joined(separator: "\t")
    }
}
