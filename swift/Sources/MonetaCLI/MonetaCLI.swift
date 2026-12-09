import ArgumentParser
import Foundation
import MonetaCore

@main
struct MonetaCLI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "moneta",
        abstract: "Calendar and todos from the command line.",
        version: "0.1.0",
        subcommands: [
            Add.self, Events.self, AgendaCommand.self, Calendars.self, FreeBusy.self, Colors.self, Settings.self, Todos.self, Lists.self,
            Sync.self, Outbox.self, Auth.self, Accounts.self,
        ]
    )
}

struct GlobalOptions: ParsableArguments {
    @Flag(help: "Print stable JSON.") var json = false
    @Option(help: "Use a separate database and session.") var profile = "default"

    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    func open() async throws -> Moneta {
        if let path = environment["MONETA_FAKE"], !path.isEmpty {
            let faults = try (environment["MONETA_FAKE_FAULTS"] ?? "").split(separator: ",").map(FakeFault.init(name:))
            return try await Moneta.open(.fake(file: URL(filePath: path), faults: faults))
        }
        guard try vault.load() != nil else { throw ValidationError("Run moneta auth login first.") }
        let moneta = try await openBackend(browser: false)
        if await moneta.currentCalendars().isEmpty { try await moneta.syncNow() }
        return moneta
    }

    func openTodos() async throws -> Moneta {
        if let path = environment["MONETA_FAKE"], !path.isEmpty { return try await open() }
        guard try vault.load() != nil else { throw ValidationError("Run moneta auth login first.") }
        return try await openBackend(browser: false)
    }

    func openBackend(browser: Bool) async throws -> Moneta {
        guard let url = URL(string: environment["MONETA_BACKEND"] ?? BackendConfiguration.localhost.absoluteString),
              url.scheme != nil, url.host != nil else {
            throw ValidationError("MONETA_BACKEND must be a URL such as http://localhost:8787.")
        }
        let presenter = LoopbackPresenter(browser: browser ? .system : .printed)
        let directory = URL.applicationSupportDirectory.appending(path: "Moneta/\(profile)")
        let backend = BackendConfiguration(
            url: url, vault: vault, presenter: presenter,
            googleCalendarAPI: environment["GOOGLE_CALENDAR_API_BASE"].flatMap { URL(string: $0) }
        )
        return try await Moneta.open(.device(directory: directory, backend: backend))
    }

    private var vault: any SessionVault {
        guard let file = environment["MONETA_SESSION_FILE"], !file.isEmpty else { return KeychainSessionVault(profile: profile) }
        return FileSessionVault(file: URL(filePath: file))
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

    func calendar(named reference: String?) async throws -> CalendarEntry {
        do {
            return try await currentCalendars().resolving(reference)
        } catch {
            throw ValidationError(error.description)
        }
    }
}

extension FakeFault {
    init(name: Substring) throws {
        switch name {
        case "transient": self = .transient
        case "rejected": self = .rejected
        case "crash-after-apply": self = .crashAfterApply
        default: throw ValidationError("MONETA_FAKE_FAULTS takes transient, rejected or crash-after-apply, not \(name).")
        }
    }
}

extension EventID: ExpressibleByArgument {}
extension Identifier: ExpressibleByArgument {}
