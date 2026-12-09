import ArgumentParser
import Foundation
import MonetaCore

struct Todos: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List, add, edit, complete, reorder, delete and undo todos.",
        discussion: "A todo is named by its id, a unique id prefix or its title (any case).",
        subcommands: [List.self, Add.self, Edit.self, Done.self, Undone.self, Delete.self, Move.self, Undo.self],
        defaultSubcommand: List.self
    )

    enum DueWindow: String, ExpressibleByArgument, CaseIterable {
        case today, week, overdue
        case undated = "none"

        var filter: TodoFilter.Due {
            switch self {
            case .today: .today
            case .week: .week
            case .overdue: .overdue
            case .undated: .undated
            }
        }
    }

    struct List: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Option(help: "Only this list.") var list: String?
        @Option(help: "today, week, overdue or none.") var due: DueWindow?
        @Flag(help: "Show done todos instead of open ones.") var done = false

        func run() async throws {
            let moneta = try await global.openTodos()
            let filter = try await TodoFilter(list: moneta.list(list)?.id, due: due?.filter, status: done ? .done : .open)
            await global.output.todos(moneta.todos(filter).first { _ in true } ?? [], lists: moneta.listNames())
        }
    }

    struct Add: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var title: String
        @Option(help: "List name or id. Default: Inbox.") var list: String?
        @Option(help: "Due: tomorrow, fri 5pm, 2026-12-10.") var due: String?
        @Option(name: .customLong("for"), help: "Estimate such as 25m or 1h30m.") var length: String?
        @Option var notes: String?

        func run() async throws {
            let moneta = try await global.openTodos()
            var draft = TodoDraft(title: title)
            draft.list = try await moneta.list(list)?.id
            draft.due = try due.map { try When.argument($0).due }
            draft.estimate = try length.map { .seconds(try Length.seconds($0)) }
            draft.notes = notes
            try await global.output.todoReceipt(moneta.send(.todo(.create(draft))), "created", moneta)
        }
    }

    struct Edit: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var todo: String
        @Option var title: String?
        @Option(help: "Due: tomorrow, fri 5pm, 2026-12-10, or none.") var due: String?
        @Option(name: .customLong("for"), help: "Estimate such as 25m or 1h30m.") var length: String?
        @Option var notes: String?
        @Option(help: "List name or id.") var list: String?

        func run() async throws {
            let moneta = try await global.openTodos()
            let id = try await moneta.todo(todo).id
            let list = try await moneta.list(list)?.id
            let clearsDue = due == "none"
            let newDue = clearsDue ? nil : try due.map { try When.argument($0).due }
            let estimate = try length.map { Duration.seconds(try Length.seconds($0)) }
            let receipt = try await moneta.send(.todo(.edit(id) { [title, notes] todo in
                if let title { todo.title = title }
                if let notes { todo.notes = notes }
                if let list { todo.list = list }
                if let estimate { todo.estimate = estimate }
                if clearsDue { todo.due = nil } else if let newDue { todo.due = newDue }
            }))
            await global.output.todoReceipt(receipt, "edited", moneta, id)
        }
    }

    struct Done: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var todo: String

        func run() async throws {
            let moneta = try await global.openTodos()
            let id = try await moneta.todo(todo).id
            try await global.output.todoReceipt(moneta.send(.todo(.complete(id))), "done", moneta, id)
        }
    }

    struct Undone: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var todo: String

        func run() async throws {
            let moneta = try await global.openTodos()
            let id = try await moneta.todo(todo).id
            try await global.output.todoReceipt(moneta.send(.todo(.reopen(id))), "reopened", moneta, id)
        }
    }

    struct Delete: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var todo: String

        func run() async throws {
            let moneta = try await global.openTodos()
            let id = try await moneta.todo(todo).id
            try await global.output.todoReceipt(moneta.send(.todo(.delete(id))), "deleted", moneta)
        }
    }

    struct Move: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var todo: String
        @Option var before: String?
        @Option var after: String?
        @Flag var top = false
        @Flag var bottom = false
        @Option(help: "List for --top or --bottom. Default: the todo's list.") var list: String?

        func validate() throws {
            guard [before != nil, after != nil, top, bottom].filter({ $0 }).count == 1 else {
                throw ValidationError("Give exactly one of --before, --after, --top or --bottom.")
            }
            guard list == nil || top || bottom else { throw ValidationError("--list goes with --top or --bottom.") }
        }

        func run() async throws {
            let moneta = try await global.openTodos()
            let item = try await moneta.todo(todo)
            let list = try await moneta.list(list)?.id ?? item.todo.list
            let placement: TodoPlacement = if let before {
                .before(try await moneta.todo(before).id)
            } else if let after {
                .after(try await moneta.todo(after).id)
            } else {
                top ? .top(of: list) : .bottom(of: list)
            }
            try await global.output.todoReceipt(moneta.send(.todo(.move(item.id, placement))), "moved", moneta, item.id)
        }
    }

    struct Undo: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var receipt: ReceiptID

        func run() async throws {
            let moneta = try await global.openTodos()
            try await global.output.todoReceipt(moneta.send(.undo(receipt)), "undid \(receipt)", moneta)
        }
    }
}
