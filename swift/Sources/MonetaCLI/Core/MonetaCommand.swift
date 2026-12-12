import ArgumentParser
import Foundation
import Moneta

@main
struct Root: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "moneta",
        subcommands: [Auth.self, Accounts.self]
    )
}

extension AccountKind: ExpressibleByArgument {}
