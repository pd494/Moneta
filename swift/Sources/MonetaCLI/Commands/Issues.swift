import ArgumentParser
import Moneta

struct Issues: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Search and close GitHub issues, GitHub pull requests and Linear issues.",
        subcommands: [Search.self, Show.self, Close.self, Reopen.self]
    )

    struct Search: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Issues assigned to you and pull requests that ask for your review."
        )
        @OptionGroup var out: Output
        @Argument var text = ""
        @Option var state: Issue.Filter = .open

        func run() async throws {
            let issues = try await moneta.searchIssues(text, state: state)
            try out.emit(issues, issues.map(\.line))
        }
    }

    struct Show: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument(help: "owner/repo#12, ENG-42 or a GitHub or Linear URL.") var issue: Issue.Reference

        func run() async throws {
            let issue = try await moneta.issue(issue)
            try out.emit(issue, [issue.line])
        }
    }

    struct Close: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var issue: Issue.Reference

        func run() async throws {
            let issue = try await moneta.issue(issue, open: false)
            try out.emit(issue, ["closed \(issue.line)"])
        }
    }

    struct Reopen: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var issue: Issue.Reference

        func run() async throws {
            let issue = try await moneta.issue(issue, open: true)
            try out.emit(issue, ["reopened \(issue.line)"])
        }
    }
}
