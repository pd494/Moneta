import Foundation
import Testing

@testable import Moneta

private func issue(_ id: String, _ kind: Issue.Kind, _ state: String = "open") -> Issue {
    Issue(kind: kind, id: id, title: id, state: state, url: URL(string: "https://example.com/\(id.hashValue)")!)
}

private let github = [
    issue("example/web#9", .githubPullRequest, "draft"),
    issue("example/app#80", .githubPullRequest),
    issue("example/web#3", .githubIssue),
]

@Test(arguments: [
    (IssueGrouping.place, ["example/app": ["example/app#80"], "example/web": ["example/web#9", "example/web#3"]], ["example/app", "example/web"]),
    (.state, ["Draft": ["example/web#9"], "Open": ["example/app#80", "example/web#3"]], ["Draft", "Open"]),
    (.kind, ["Pull requests": ["example/web#9", "example/app#80"], "Issues": ["example/web#3"]], ["Pull requests", "Issues"]),
])
func gitHubIssuesAreGrouped(by grouping: IssueGrouping, members: [String: [String]], order: [String]) {
    let groups = grouping.groups(of: github)
    #expect(groups.map(\.id) == order)
    for group in groups { #expect(group.issues.map(\.id) == members[group.id]) }
}

@Test func linearIssuesAreGroupedByTeam() {
    let groups = IssueGrouping.place.groups(of: [issue("MON-14", .linearIssue, "Todo"), issue("ENG-2", .linearIssue, "Todo"), issue("MON-3", .linearIssue, "Backlog")])
    #expect(groups.map(\.id) == ["ENG", "MON"])
    #expect(groups.last?.issues.map(\.id) == ["MON-14", "MON-3"])
}
