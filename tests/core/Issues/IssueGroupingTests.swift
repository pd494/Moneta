import Foundation
import Testing

@testable import Moneta
import struct Moneta.Issue

private func issues(_ list: [(id: String, kind: String, state: String)]) throws -> [Issue] {
    let json = list.map { #"{"kind":"\#($0.kind)","id":"\#($0.id)","title":"t","state":"\#($0.state)","isOpen":true,"url":"https://example.com"}"# }
    return try JSONDecoder().decode([Issue].self, from: Data("[\(json.joined(separator: ","))]".utf8))
}

private let github = [
    (id: "example/web#9", kind: "githubPullRequest", state: "draft"),
    (id: "example/app#80", kind: "githubPullRequest", state: "open"),
    (id: "example/web#3", kind: "githubIssue", state: "open"),
]

@Test(arguments: [
    (IssueGrouping.place, ["example/app": ["example/app#80"], "example/web": ["example/web#9", "example/web#3"]], ["example/app", "example/web"]),
    (.state, ["Draft": ["example/web#9"], "Open": ["example/app#80", "example/web#3"]], ["Draft", "Open"]),
    (.kind, ["Pull requests": ["example/web#9", "example/app#80"], "Issues": ["example/web#3"]], ["Pull requests", "Issues"]),
])
func gitHubIssuesAreGrouped(by grouping: IssueGrouping, members: [String: [String]], order: [String]) throws {
    let groups = try grouping.groups(of: issues(github))
    #expect(groups.map(\.id) == order)
    for group in groups { #expect(group.issues.map(\.id) == members[group.id]) }
}

@Test func linearIssuesAreGroupedByTeam() throws {
    let groups = try IssueGrouping.place.groups(of: issues(["MON-14", "ENG-2", "MON-3"].map { ($0, "linearIssue", "Todo") }))
    #expect(groups.map(\.id) == ["ENG", "MON"])
    #expect(groups.last?.issues.map(\.id) == ["MON-14", "MON-3"])
}
