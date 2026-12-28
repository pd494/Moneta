import Foundation
import Testing

@testable import Moneta

struct IssueCacheTests {
    @Test func eachAccountKeepsItsLatestIssuesUntilForgotten() async throws {
        let cache = IssueCache(LocalDatabase())
        let issues = ["MON-1", "MON-2"].map {
            Issue(kind: .linearIssue, id: $0, title: "Fix the crash", state: "Todo", assignee: "Sam", url: URL(string: "https://linear.app/acme/issue/\($0)")!)
        }
        #expect(try await cache.issues(of: "a") == nil)
        cache.keep(issues, of: "a")
        cache.keep([issues[1]], of: "a")
        cache.keep([], of: "b")
        #expect(try await cache.issues(of: "a") == [issues[1]])
        #expect(try await cache.issues(of: "b") == [])
        cache.forget("a")
        #expect(try await cache.issues(of: "a") == nil)
        cache.clear()
        #expect(try await cache.issues(of: "b") == nil)
    }
}
