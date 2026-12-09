import ArgumentParser
import MonetaCore

struct Accounts: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List, link and unlink provider accounts.",
        subcommands: [List.self, Link.self, Unlink.self],
        defaultSubcommand: List.self
    )

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List linked accounts.")

        @OptionGroup var global: GlobalOptions

        func run() async throws {
            global.output.accounts(try await global.openBackend(browser: false).accounts())
        }
    }

    struct Link: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Link another account in a browser.")

        @OptionGroup var global: GlobalOptions
        @Argument(help: "google, microsoft, github or linear.") var kind: AccountKind
        @Flag(help: "Print the link URL instead of opening a browser.") var noBrowser = false

        func run() async throws {
            let moneta = try await global.openBackend(browser: !noBrowser)
            global.output.accounts([try await moneta.link(kind)], heading: "Linked.")
        }
    }

    struct Unlink: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove a linked account and its stored grant.")

        @OptionGroup var global: GlobalOptions
        @Argument var account: AccountID

        func run() async throws {
            let moneta = try await global.openBackend(browser: false)
            try await moneta.unlink(account)
            global.output.accounts(try await moneta.accounts(), heading: "Unlinked.")
        }
    }
}
