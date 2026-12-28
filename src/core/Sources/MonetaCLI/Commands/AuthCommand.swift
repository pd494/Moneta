import ArgumentParser
import Foundation
import Moneta

func show(_ url: URL, open: Bool) {
    FileHandle.standardError.write(Data("\(url)\n".utf8))
    if open { _ = try? Process.run(URL(filePath: "/usr/bin/open"), arguments: [url.absoluteString]) }
}

struct Auth: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Sign in and out, or delete your Moneta account.", subcommands: [Login.self, Logout.self, Delete.self, Status.self])

    struct Login: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Flag(help: "Print the sign-in URL instead of opening a browser.") var noOpen = false

        func run() async throws {
            let accounts = try await moneta.backend.signIn { [noOpen] in show($0, open: !noOpen) }
            try out.emit(accounts, accounts.map(\.line))
        }
    }

    struct Logout: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Flag(help: "End every session of this user.") var all = false

        func run() async throws {
            if all {
                try await moneta.backend.signOutEverywhere()
            } else {
                try await moneta.backend.signOut()
                await moneta.backend.finishSignOuts()
            }
            try out.emit(["signedIn": false], ["signed out"])
        }
    }

    struct Delete: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete your Moneta account and everything it stores.")
        @OptionGroup var out: Output
        @Flag(help: "Confirm that the account and all its to-dos are deleted.") var yes = false

        func validate() throws {
            if !yes { throw ValidationError("This deletes your Moneta account and all its to-dos. Pass --yes to confirm.") }
        }

        func run() async throws {
            try await moneta.backend.deleteAccount()
            try out.emit(["deleted": true], ["deleted the account"])
        }
    }

    struct Status: AsyncParsableCommand {
        @OptionGroup var out: Output

        func run() async throws {
            var signedIn = true
            do {
                _ = try await moneta.backend.accounts()
            } catch let error as HTTPError where error.status == 401 {
                signedIn = false
            }
            try out.emit(["signedIn": signedIn], [signedIn ? "signed in" : "signed out"])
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
            let accounts = try await moneta.backend.accounts()
            try out.emit(accounts, accounts.map(\.line))
        }
    }

    struct Link: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var kind: AccountKind
        @Flag(help: "Print the link URL instead of opening a browser.") var noOpen = false

        func run() async throws {
            let account = try await moneta.backend.link(kind) { [noOpen] in show($0, open: !noOpen) }
            try out.emit(account, ["linked \(account.line)"])
        }
    }
}
