import ArgumentParser
import Moneta

struct Issues: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Search and close GitHub issues, GitHub pull requests and Linear issues.",
        subcommands: [Search.self, Show.self, Close.self, Reopen.self, Import.self, Schedule.self, Unschedule.self]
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

    struct Import: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Make a todo from an issue, or show the todo it already has. Done on the todo closes the issue.")
        @OptionGroup var out: Output
        @Argument var issue: Issue.Reference
        @Option(help: "A list name or id.") var list = "inbox"

        func run() async throws {
            let todo = try await moneta.importIssue(try await moneta.issue(issue), into: list)
            try out.emit(todo, ["imported\t\(todo.line)"])
        }
    }

    struct Schedule: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Put an issue or pull request on the calendar as its todo, or move its block.")
        @OptionGroup var out: Output
        @OptionGroup var block: BlockFields
        @Argument var issue: Issue.Reference

        func run() async throws {
            let event = try await moneta.block(try await moneta.importIssue(try await moneta.issue(issue)), in: block.calendar, try await block.edit())
            try out.emit(event, ["scheduled " + event.line(in: try await moneta.timeZone(block.timeZone))])
        }
    }

    struct Unschedule: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete the calendar blocks of an issue or pull request.")
        @OptionGroup var out: Output
        @Argument var issue: Issue.Reference

        func run() async throws {
            let issue = try await moneta.issue(issue)
            if let todo = try await moneta.todo(of: issue) { try await moneta.unblock(todo) }
            try out.emit(["unscheduled": issue.id], ["unscheduled \(issue.id)"])
        }
    }
}
