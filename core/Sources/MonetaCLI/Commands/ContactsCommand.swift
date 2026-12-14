import ArgumentParser
import Moneta

struct Contacts: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Search contacts.", subcommands: [Search.self])

    struct Search: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var text: String
        @Option(help: "Photo size in pixels.") var size: Int?

        func run() async throws {
            let contacts = try await moneta.contacts(matching: text, photoSize: size)
            try out.emit(contacts, contacts.map(\.line))
        }
    }
}
