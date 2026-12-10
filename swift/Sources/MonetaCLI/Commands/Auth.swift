import ArgumentParser
import Foundation
import Moneta

func show(_ url: URL, open: Bool) {
    FileHandle.standardError.write(Data("\(url)\n".utf8))
    if open { _ = try? Process.run(URL(filePath: "/usr/bin/open"), arguments: [url.absoluteString]) }
}

struct Auth: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Sign in and out.", subcommands: [Login.self, Logout.self, Status.self])

    struct Login: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Flag(help: "Print the sign-in URL instead of opening a browser.") var noOpen = false

        func run() async throws {
            let browser = !noOpen
            let accounts = try await moneta.signIn { show($0, open: browser) }
            try out.emit(accounts, accounts.map(\.line))
        }
    }

    struct Logout: AsyncParsableCommand {
        @OptionGroup var out: Output

        func run() async throws {
            try await moneta.signOut()
            try out.emit(["signedIn": false], ["signed out"])
        }
    }

    struct Status: AsyncParsableCommand {
        @OptionGroup var out: Output

        func run() async throws {
            do {
                _ = try await moneta.accounts()
            } catch let error as HTTPError where error.status == 401 {
                try out.emit(["signedIn": false], ["signed out"])
                return
            }
            try out.emit(["signedIn": true], ["signed in"])
        }
    }
}

struct Accounts: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List linked accounts, or link another.", subcommands: [List.self, Link.self], defaultSubcommand: List.self
    )

    struct List: AsyncParsableCommand {
        @OptionGroup var out: Output

        func run() async throws {
            let accounts = try await moneta.accounts()
            try out.emit(accounts, accounts.map(\.line))
        }
    }

    struct Link: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var kind: AccountKind

        func run() async throws {
            let account = try await moneta.link(kind) { show($0, open: true) }
            try out.emit(account, ["linked \(account.line)"])
        }
    }
}
