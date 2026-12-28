import ArgumentParser
import Moneta

struct Issues: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Search and close GitHub issues, GitHub pull requests and Linear issues.",
        subcommands: [Search.self, Show.self, Close.self, Reopen.self, Import.self, Schedule.self, Unschedule.self]
    )

    struct Search: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "GitHub issues and pull requests you opened, are assigned or should review, and Linear issues assigned to you."
        )
        @OptionGroup var out: Output
        @Argument var text = ""
        @Option var state: Issue.Filter = .open

        func run() async throws {
            let issues = try await moneta.issues.search(text, state: state)
            try out.emit(issues, issues.map(\.line))
        }
    }

    struct Show: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument(help: "owner/repo#12, ENG-42 or a GitHub or Linear URL.") var issue: Issue.Reference

        func run() async throws {
            let issue = try await moneta.issues.issue(issue)
            try out.emit(issue, [issue.line])
        }
    }

    struct Close: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var issue: Issue.Reference

        func run() async throws {
            let issue = try await moneta.todos.setIssue(issue, open: false)
            try out.emit(issue, ["closed \(issue.line)"])
        }
    }

    struct Reopen: AsyncParsableCommand {
        @OptionGroup var out: Output
        @Argument var issue: Issue.Reference

        func run() async throws {
            let issue = try await moneta.todos.setIssue(issue, open: true)
            try out.emit(issue, ["reopened \(issue.line)"])
        }
    }

    struct Import: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Make a todo from an issue, or show the todo it already has. Done on the todo closes the issue.")
        @OptionGroup var out: Output
        @Argument var issue: Issue.Reference
        @Option(help: "A list name or id.") var list = "inbox"

        func run() async throws {
            let todo = try await moneta.todos.importIssue(try await moneta.issues.issue(issue), into: list)
            try out.emit(todo, ["imported\t\(todo.line(in: .current))"])
        }
    }

    struct Schedule: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Put an issue or pull request on the calendar as its todo, or move its block.")
        @OptionGroup var out: Output
        @OptionGroup var block: BlockFields
        @Argument var issue: Issue.Reference

        func run() async throws {
            try await block.schedule(try await moneta.todos.importIssue(try await moneta.issues.issue(issue)), out)
        }
    }

    struct Unschedule: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete the calendar blocks of an issue or pull request.")
        @OptionGroup var out: Output
        @Argument var issue: Issue.Reference

        func run() async throws {
            let issue = try await moneta.issues.issue(issue)
            if let todo = try await moneta.todos.todo(of: issue) { try await moneta.timeBlocking.unblock([todo]) }
            try out.emit(["unscheduled": issue.id], ["unscheduled \(issue.id)"])
        }
    }
}
