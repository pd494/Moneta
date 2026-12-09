import ArgumentParser

@main
struct MonetaCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "moneta",
        abstract: "Calendar and todos from the command line.",
        version: "0.1.0"
    )
}
