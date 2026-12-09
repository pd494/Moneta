import ArgumentParser
import MonetaCore

struct Sync: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Send pending writes, then pull remote changes.")

    @OptionGroup var global: GlobalOptions

    func run() async throws {
        let moneta = try await global.openTodos()
        let report = try await moneta.syncNow()
        await global.output.sync(report, moneta.status().first { _ in true })
    }
}

struct Outbox: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List pending and failed writes, and retry or drop failed ones.",
        subcommands: [List.self, Retry.self, Drop.self],
        defaultSubcommand: List.self
    )

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List pending and failed writes.")

        @OptionGroup var global: GlobalOptions

        func run() async throws {
            let moneta = try await global.openTodos()
            await global.output.outbox(moneta.outbox().first { _ in true } ?? [])
        }
    }

    struct Retry: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Send a failed op and the rest of its plan again.")

        @OptionGroup var global: GlobalOptions
        @Argument var op: OutboxItem.ID

        func run() async throws {
            let moneta = try await global.openTodos()
            try await moneta.retry(op)
            await global.output.outbox(moneta.outbox().first { _ in true } ?? [])
        }
    }

    struct Drop: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Discard a failed op and the rest of its plan.")

        @OptionGroup var global: GlobalOptions
        @Argument var op: OutboxItem.ID

        func run() async throws {
            let moneta = try await global.openTodos()
            try await moneta.drop(op)
            await global.output.outbox(moneta.outbox().first { _ in true } ?? [])
        }
    }
}

extension OutboxItem.ID: ExpressibleByArgument {}
