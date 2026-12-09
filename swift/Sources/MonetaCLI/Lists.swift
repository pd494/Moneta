import ArgumentParser
import MonetaCore

struct Lists: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List, create, rename, delete and reorder todo lists.",
        discussion: "A list is named by its id, a unique id prefix or its name (any case). The Inbox always exists.",
        subcommands: [List.self, Create.self, Rename.self, Delete.self, Move.self],
        defaultSubcommand: List.self
    )

    struct List: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions

        func run() async throws {
            let moneta = try await global.openTodos()
            await global.output.lists(moneta.lists().first { _ in true } ?? [])
        }
    }

    struct Create: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var name: String

        func run() async throws {
            let moneta = try await global.openTodos()
            try await global.output.listReceipt(moneta.send(.list(.create(name: name))), "created", moneta)
        }
    }

    struct Rename: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var list: String
        @Argument var name: String

        func run() async throws {
            let moneta = try await global.openTodos()
            let id = try await moneta.list(list)!.id
            try await global.output.listReceipt(moneta.send(.list(.rename(id, to: name))), "renamed", moneta)
        }
    }

    struct Delete: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var list: String

        func run() async throws {
            let moneta = try await global.openTodos()
            let id = try await moneta.list(list)!.id
            try await global.output.listReceipt(moneta.send(.list(.delete(id))), "deleted", moneta)
        }
    }

    struct Move: AsyncParsableCommand {
        @OptionGroup var global: GlobalOptions
        @Argument var list: String
        @Option var before: String?
        @Option var after: String?
        @Flag var top = false
        @Flag var bottom = false

        func validate() throws {
            guard [before != nil, after != nil, top, bottom].filter({ $0 }).count == 1 else {
                throw ValidationError("Give exactly one of --before, --after, --top or --bottom.")
            }
        }

        func run() async throws {
            let moneta = try await global.openTodos()
            let id = try await moneta.list(list)!.id
            let placement: ListPlacement = if let before {
                .before(try await moneta.list(before)!.id)
            } else if let after {
                .after(try await moneta.list(after)!.id)
            } else {
                top ? .first : .last
            }
            try await global.output.listReceipt(moneta.send(.list(.move(id, placement))), "moved", moneta)
        }
    }
}
