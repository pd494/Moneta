import ArgumentParser
import MonetaCore

struct Auth: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Sign in to Moneta.",
        subcommands: [Login.self, Logout.self, Status.self]
    )

    struct Login: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Sign in with Google or Microsoft in a browser.")

        @OptionGroup var global: GlobalOptions
        @Option(help: "google or microsoft.") var with: SignInProvider = .google
        @Flag(help: "Print the sign-in URL instead of opening a browser.") var noBrowser = false

        func run() async throws {
            let moneta = try await global.openBackend(browser: !noBrowser)
            global.output.accounts(try await moneta.signIn(with: with), heading: "Signed in.")
        }
    }

    struct Logout: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Forget the session on this device.")

        @OptionGroup var global: GlobalOptions

        func run() async throws {
            try await global.openBackend(browser: false).signOut()
            global.output.session(nil)
        }
    }

    struct Status: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show whether this device is signed in.")

        @OptionGroup var global: GlobalOptions

        func run() async throws {
            let moneta = try await global.openBackend(browser: false)
            do {
                global.output.session(try await moneta.accounts())
            } catch MonetaError.signedOut {
                global.output.session(nil)
            }
        }
    }
}

extension SignInProvider: ExpressibleByArgument {}
extension AccountKind: ExpressibleByArgument {}
