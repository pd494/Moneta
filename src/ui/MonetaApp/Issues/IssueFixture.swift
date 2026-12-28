#if DEBUG
import Foundation
import Moneta

enum IssueFixture {
    static let on = UserDefaults.standard.bool(forKey: "issues")

    static let assigned: [AccountKind: [Issue]] = on ? [.linear: linear, .github: github] : [:]

    private static let linear = [
        ("MON-14", "Show an empty state in the agenda", "Todo"),
        ("MON-22", "Ship repeat rules for events that move across a clock change and keep every exception", "In Progress"),
        ("MON-31", "Plan the offsite", "Backlog"),
        ("MON-40", "Fix sync", "Todo"),
    ].map { Issue(kind: .linearIssue, id: $0, title: $1, state: $2, url: URL(string: "https://linear.app/example/issue/\($0)")!) }

    private static let github = [
        (Issue.Kind.githubIssue, 82, "Calendar loses its place after a time zone change", "open"),
        (.githubPullRequest, 97, "Review the onboarding copy", "draft"),
        (.githubIssue, 104, "Dark mode flickers", "open"),
    ].map { kind, number, title, state in
        let path = kind == .githubPullRequest ? "pull" : "issues"
        return Issue(kind: kind, id: "example/app#\(number)", title: title, state: state, url: URL(string: "https://github.com/example/app/\(path)/\(number)")!)
    }
}
#endif
