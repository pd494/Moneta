import ArgumentParser
import MonetaCore

extension Events {
    struct Move: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Move an event to another calendar. The id stays the same.")

        @OptionGroup var global: GlobalOptions
        @Argument var id: EventID
        @Option(help: "Destination calendar id or name.") var to: String

        func run() async throws {
            let moneta = try await global.open()
            let destination = try await moneta.calendar(named: to).id
            try await global.output.receipt(moneta.send(.event(.move(id, to: destination))), "moved", moneta, id)
        }
    }

    struct Copy: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Copy an event into another calendar as a new event.")

        @OptionGroup var global: GlobalOptions
        @Argument var id: EventID
        @Option(help: "Destination calendar id or name.") var to: String

        func run() async throws {
            let moneta = try await global.open()
            let destination = try await moneta.calendar(named: to).id
            try await global.output.receipt(moneta.send(.event(.duplicate(id, into: destination))), "copied", moneta)
        }
    }

    struct Duplicate: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Copy an event into its own calendar as a new event.")

        @OptionGroup var global: GlobalOptions
        @Argument var id: EventID

        func run() async throws {
            let moneta = try await global.open()
            let calendar = try await moneta.occurrence(id).event.calendar
            try await global.output.receipt(moneta.send(.event(.duplicate(id, into: calendar))), "duplicated", moneta)
        }
    }
}
