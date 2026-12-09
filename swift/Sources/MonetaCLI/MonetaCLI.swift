import ArgumentParser
import Foundation
import MonetaCore

@main
struct MonetaCLI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "moneta",
        abstract: "Calendar and todos from the command line.",
        version: "0.1.0",
        subcommands: [Events.self]
    )
}

struct GlobalOptions: ParsableArguments {
    @Flag(help: "Print stable JSON.") var json = false

    func open() async throws -> Moneta {
        guard let path = ProcessInfo.processInfo.environment["MONETA_FAKE"], !path.isEmpty else {
            throw ValidationError("Set MONETA_FAKE=<file> to use the fake provider. Sign-in is not available yet.")
        }
        return try await Moneta.open(.fake(file: URL(filePath: path)))
    }

    var output: Output { Output(json: json) }
}

extension Moneta {
    func occurrence(_ id: EventID) async throws -> Occurrence {
        guard let occurrence = await event(id).first(where: { _ in true }) ?? nil else {
            throw ValidationError("No event has the id \(id).")
        }
        return occurrence
    }

    func calendar(named name: String?) async throws -> CalendarEntry {
        let calendars = await calendars().first { _ in true } ?? []
        let match = calendars.first { name == nil ? $0.isPrimary : $0.name == name || $0.id.remote == name }
        guard let match else { throw ValidationError("No calendar is named \(name ?? "primary").") }
        return match
    }
}

extension EventID: ExpressibleByArgument {}
extension Identifier: ExpressibleByArgument {}
