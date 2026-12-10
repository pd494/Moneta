import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct IssuesTests {
    let moneta: Moneta
    let githubToken: String
    let linearToken: String
    let repo = "pd494/moneta-e2e"

    init() async throws {
        moneta = Moneta(backend: try #require(ProcessInfo.processInfo.environment["MONETA_BACKEND"].flatMap { URL(string: $0) }))
        githubToken = try await mint("github")
        linearToken = try await mint("linear")
    }

    func hub(_ method: String, _ path: String, _ body: Object? = nil) async throws -> (status: Int, object: Object) {
        let text = try body.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }
        return try await request(method, URL(string: "https://api.github.com/" + path)!, bearer: githubToken, body: text)
    }

    func graph(_ query: String, _ variables: Object = [:]) async throws -> Object {
        let body = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let reply = try await request(
            "POST", URL(string: "https://api.linear.app/graphql")!, bearer: linearToken, body: String(decoding: body, as: UTF8.self)
        ).object
        try #require(reply["errors"] == nil, "Linear answered \(reply["errors"] ?? "")")
        return try #require(reply["data"] as? Object)
    }

    func directSearch(_ query: String) async throws -> [Object] {
        var items: [Object] = []
        var page = 1
        while true {
            let reply = try await hub("GET", "search/issues?q=\(moneta.segment(query))&per_page=100&page=\(page)")
            try #require(reply.status == 200, "search answered \(reply.status): \(reply.object["message"] ?? "")")
            let batch = reply.object["items"] as? [Object] ?? []
            items += batch
            if batch.count < 100 { return items }
            page += 1
        }
    }

    func urls(_ items: [Object], _ key: String) -> [String] {
        items.compactMap { $0[key] as? String }.sorted()
    }

    func eventually(_ check: () async throws -> Bool) async throws -> Bool {
        for _ in 0..<12 {
            if try await check() { return true }
            try await Task.sleep(for: .seconds(5))
        }
        return false
    }

    func cleaning(_ cleanup: () async throws -> Void, _ body: () async throws -> Void) async throws {
        do {
            try await body()
        } catch {
            try? await cleanup()
            throw error
        }
        try await cleanup()
    }

    func assigned(_ id: String, _ text: Int, _ state: Moneta::Issue.Filter) async throws -> Bool {
        try await moneta.searchGitHub("\(text) assignee:@me", state: state).contains { $0.id == id }
    }

    func listed(_ id: String, _ text: Int, _ state: Moneta::Issue.Filter) async throws -> Bool {
        try await moneta.searchLinear("\(text)", state: state).contains { $0.id == id }
    }

    func createLinear(_ title: String, assigned: Bool) async throws -> (uuid: String, identifier: String) {
        let viewer = try #require(try await graph("{ viewer { id teams { nodes { id } } } }")["viewer"] as? Object)
        let team = try #require(((viewer["teams"] as? Object)?["nodes"] as? [Object])?.first?["id"] as? String)
        var input: Object = ["teamId": team, "title": title]
        if assigned { input["assigneeId"] = viewer["id"] }
        let create = try await graph("mutation($input: IssueCreateInput!) { issueCreate(input: $input) { issue { id identifier } } }", ["input": input])
        let issue = try #require(((create["issueCreate"] as? Object)?["issue"] as? Object))
        return (try #require(issue["id"] as? String), try #require(issue["identifier"] as? String))
    }

    func deleteLinear(_ uuid: String) async throws {
        _ = try await graph("mutation($id: String!) { issueDelete(id: $id) { success } }", ["id": uuid])
    }

    func refuses(_ identifier: String, because removal: String) async {
        for open in [false, true] {
            let error = await #expect(throws: HTTPError.self) { try await moneta.issue(.linear(identifier: identifier), open: open) }
            #expect(error?.errorDescription == "Linear: \(removal == "deleted" ? 410 : 409) \(identifier) is \(removal)")
        }
    }

    @Test func defaultSearchMatchesDirectReads() async throws {
        let assigned = try await directSearch("assignee:@me is:open")
        let review = try await directSearch("is:pr review-requested:@me is:open")
        var expected = Array(Set(urls(assigned, "html_url") + urls(review, "html_url")))
        let closed = #"["completed","canceled","duplicate"]"#
        let direct = try await graph(
            "{ issues(first: 100, filter: {assignee: {isMe: {eq: true}}, state: {type: {nin: \(closed)}}}) { nodes { url } } }")
        let nodes = ((direct["issues"] as? Object)?["nodes"] as? [Object]) ?? []
        expected += urls(nodes, "url")
        let actual = try await moneta.searchIssues("", state: .open).map(\.url.absoluteString)
        #expect(!actual.isEmpty)
        #expect(actual.sorted() == expected.sorted())
    }

    @Test func aGitHubIssueLivesThroughCloseAndReopen() async throws {
        let stamp = Int(Date.now.timeIntervalSince1970)
        let title = "Moneta e2e \(stamp) 日本語 🌍 café"
        let me = try #require(try await hub("GET", "user").object["login"] as? String)
        let created = try await hub("POST", "repos/\(repo)/issues", ["title": title, "assignees": [me]]).object
        let number = try #require(created["number"] as? Int)
        let path = "repos/\(repo)/issues/\(number)"
        let reference = Issue.Reference.github(repo: repo, number: number)
        let id = "\(repo)#\(number)"
        try await cleaning({ _ = try await hub("PATCH", path, ["state": "closed"]) }) {
            let shown = try await moneta.issue(reference)
            let stored = try await hub("GET", path).object
            #expect(shown.kind == .githubIssue)
            #expect(shown.id == id)
            #expect(shown.title == title)
            #expect(shown.title == stored["title"] as? String)
            #expect(shown.url.absoluteString == stored["html_url"] as? String)
            #expect(shown.assignee == me)
            #expect(shown.isOpen)
            #expect(try await eventually { try await assigned(id, stamp, .open) })

            let closed = try await moneta.issue(reference, open: false)
            #expect(!closed.isOpen)
            #expect(try await hub("GET", path).object["state"] as? String == "closed")
            #expect(try await eventually { try await !assigned(id, stamp, .open) })
            #expect(try await eventually { try await assigned(id, stamp, .all) })
            #expect(try await moneta.searchIssues("\(stamp)", state: .all).contains { $0.id == id })

            let reopened = try await moneta.issue(reference, open: true)
            #expect(reopened.isOpen)
            #expect(try await hub("GET", path).object["state"] as? String == "open")

            _ = try await hub("PATCH", path, ["state": "closed", "state_reason": "not_planned"])
            let again = try await moneta.issue(reference, open: false)
            #expect(again.state == "closed")
            #expect(try await hub("GET", path).object["state_reason"] as? String == "not_planned")

            _ = try await moneta.issue(reference, open: true)
            let updated = try await hub("GET", path).object["updated_at"] as? String
            let reopenedAgain = try await moneta.issue(reference, open: true)
            #expect(reopenedAgain.isOpen)
            #expect(try await hub("GET", path).object["updated_at"] as? String == updated)
        }
        #expect(try await hub("GET", path).object["state"] as? String == "closed")
    }

    @Test(arguments: [
        ("rails/rails", 60324, "merged"),
        ("rails/rails", 60316, "closed"),
    ])
    func aPublicPullRequestShowsMergedOrClosed(repo: String, number: Int, state: String) async throws {
        let stored = try await hub("GET", "repos/\(repo)/pulls/\(number)").object
        #expect((stored["merged_at"] is String) == (state == "merged"))
        let shown = try await moneta.issue(.github(repo: repo, number: number))
        #expect(shown.state == state)
        #expect(!shown.isOpen)
        let listed = try await moneta.searchGitHub("repo:\(repo) is:pr \(number) in:title", state: .closed)
        #expect(listed.allSatisfy { !$0.isOpen })
    }

    @Test func aRenamedRepositoryRedirectsToTheIssue() async throws {
        let shown = try await moneta.issue(.github(repo: "joyent/node", number: 1))
        let stored = try await hub("GET", "repos/nodejs/node-v0.x-archive/issues/1").object
        #expect(shown.id == "nodejs/node-v0.x-archive#1")
        #expect(shown.title == stored["title"] as? String)
        #expect(shown.url.absoluteString == stored["html_url"] as? String)
    }

    @Test func aDraftGitHubPullRequestClosesWithoutMerging() async throws {
        let stamp = Int(Date.now.timeIntervalSince1970)
        let title = "Moneta e2e \(stamp) pull request"
        let base = try #require(try await hub("GET", "repos/\(repo)").object["default_branch"] as? String)
        let head = try #require((try await hub("GET", "repos/\(repo)/git/ref/heads/\(base)").object["object"] as? Object)?["sha"] as? String)
        let branch = "moneta-e2e-\(stamp)"
        _ = try await hub("POST", "repos/\(repo)/git/refs", ["ref": "refs/heads/\(branch)", "sha": head])
        var number = 0
        try await cleaning({
            if number != 0 { _ = try await hub("PATCH", "repos/\(repo)/pulls/\(number)", ["state": "closed"]) }
            _ = try await hub("DELETE", "repos/\(repo)/git/refs/heads/\(branch)")
        }) {
            let file = ["message": "Moneta e2e", "content": Data("e2e".utf8).base64EncodedString(), "branch": branch]
            _ = try await hub("PUT", "repos/\(repo)/contents/moneta-e2e-\(stamp).txt", file)
            let pull = try await hub("POST", "repos/\(repo)/pulls", ["title": title, "head": branch, "base": base, "draft": true]).object
            number = try #require(pull["number"] as? Int)
            let path = "repos/\(repo)/pulls/\(number)"
            let reference = Issue.Reference.github(repo: repo, number: number)

            let shown = try await moneta.issue(reference)
            #expect(shown.kind == .githubPullRequest)
            #expect(shown.id == "\(repo)#\(number)")
            #expect(shown.title == title)
            #expect(shown.url.absoluteString == pull["html_url"] as? String)
            #expect(shown.state == "draft")
            #expect(shown.isOpen)
            #expect(try await hub("GET", path).object["draft"] as? Bool == true)

            let closed = try await moneta.issue(reference, open: false)
            #expect(!closed.isOpen)
            #expect(closed.state == "closed")
            #expect(try await hub("GET", "repos/\(repo)/issues/\(number)").object["state"] as? String == "closed")
            #expect(try await hub("GET", path).object["merged"] as? Bool == false)

            let reopened = try await moneta.issue(reference, open: true)
            #expect(reopened.isOpen)
            #expect(reopened.state == "draft")
            #expect(try await hub("GET", "repos/\(repo)/issues/\(number)").object["state"] as? String == "open")
        }
        #expect(try await hub("GET", "repos/\(repo)/pulls/\(number)").object["state"] as? String == "closed")
        #expect(try await eventually { try await hub("GET", "repos/\(repo)/git/ref/heads/\(branch)").status == 404 })
    }

    @Test func aLinearIssueLivesThroughCloseAndReopen() async throws {
        let stamp = Int(Date.now.timeIntervalSince1970)
        let title = "Moneta e2e \(stamp) 日本語 🌍 café"
        let (uuid, identifier) = try await createLinear(title, assigned: true)
        let read = "query($id: String!) { issue(id: $id) { title url state { type } assignee { name } } }"
        func stored() async throws -> Object { try #require(try await graph(read, ["id": uuid])["issue"] as? Object) }
        func stateType() async throws -> String? { (try await stored()["state"] as? Object)?["type"] as? String }

        try await cleaning({ try await deleteLinear(uuid) }) {
            let shown = try await moneta.issue(.linear(identifier: identifier.lowercased()))
            let direct = try await stored()
            #expect(shown.kind == .linearIssue)
            #expect(shown.id == identifier)
            #expect(shown.title == title)
            #expect(shown.title == direct["title"] as? String)
            #expect(shown.url == (direct["url"] as? String).flatMap { URL(string: $0) })
            #expect(shown.assignee == (direct["assignee"] as? Object)?["name"] as? String)
            #expect(shown.isOpen)
            #expect(try await eventually { try await listed(identifier, stamp, .open) })

            let closed = try await moneta.issue(.linear(identifier: identifier), open: false)
            #expect(!closed.isOpen)
            #expect(try await stateType() == "completed")
            #expect(try await !listed(identifier, stamp, .open))
            #expect(try await eventually { try await listed(identifier, stamp, .closed) })
            #expect(try await eventually { try await listed(identifier, stamp, .all) })

            let reopened = try await moneta.issue(.linear(identifier: identifier), open: true)
            #expect(reopened.isOpen)
            #expect(try await stateType() == "unstarted")
        }
        let archived = try await graph("query($id: String!) { issue(id: $id) { archivedAt trashed } }", ["id": uuid])
        #expect((archived["issue"] as? Object)?["archivedAt"] is String)
        #expect((archived["issue"] as? Object)?["trashed"] as? Bool == true)
        let deleted = try await moneta.issue(.linear(identifier: identifier))
        #expect(deleted.state == "deleted")
        #expect(!deleted.isOpen)
        await refuses(identifier, because: "deleted")
        #expect(try await stateType() == "unstarted")
    }

    @Test func anArchivedLinearIssueCannotBeClosedOrReopened() async throws {
        let stamp = Int(Date.now.timeIntervalSince1970)
        let (uuid, identifier) = try await createLinear("Moneta e2e \(stamp) archived", assigned: false)
        try await cleaning({ try await deleteLinear(uuid) }) {
            let archive = try await graph("mutation($id: String!) { issueArchive(id: $id, trash: false) { success } }", ["id": uuid])
            #expect((archive["issueArchive"] as? Object)?["success"] as? Bool == true)
            let direct = try #require(
                try await graph("query($id: String!) { issue(id: $id) { archivedAt trashed } }", ["id": uuid])["issue"] as? Object)
            #expect(direct["archivedAt"] is String)
            #expect(direct["trashed"] as? Bool != true)
            let shown = try await moneta.issue(.linear(identifier: identifier))
            #expect(shown.state == "archived")
            #expect(!shown.isOpen)
            await refuses(identifier, because: "archived")
            let after = try #require(try await graph("query($id: String!) { issue(id: $id) { state { type } } }", ["id": uuid])["issue"] as? Object)
            #expect((after["state"] as? Object)?["type"] as? String == "unstarted")
        }
    }

    @Test func missingAndInvisibleIssuesFailLikeTheProviders() async throws {
        for (repo, number) in [(repo, 999_999), ("github/github", 1)] {
            #expect(try await hub("GET", "repos/\(repo)/issues/\(number)").status == 404)
            let reference = Issue.Reference.github(repo: repo, number: number)
            await rejects(404) { try await moneta.issue(reference) }
            await rejects(404) { try await moneta.issue(reference, open: false) }
            let error = await #expect(throws: HTTPError.self) { try await moneta.issue(reference) }
            #expect(error?.errorDescription?.hasPrefix("GitHub: 404 ") == true)
        }
        let direct = try await request(
            "POST", URL(string: "https://api.linear.app/graphql")!, bearer: linearToken,
            body: #"{"query":"{ issue(id: \"MON-999999\") { id } }"}"#
        ).object
        let message = ((direct["errors"] as? [Object])?.first)?["message"] as? String
        let error = await #expect(throws: HTTPError.self) { try await moneta.issue(.linear(identifier: "MON-999999")) }
        #expect(error?.message == message)
        #expect(error?.status == 404)
        #expect(error?.errorDescription?.hasPrefix("Linear: 404 Entity not found") == true)
    }

    @Test func searchPagesPastOneHundredResults() async throws {
        let direct = try await directSearch("involves:@me")
        #expect(direct.count > 100)
        let ours = try await moneta.searchGitHub("involves:@me", state: .all).map(\.url.absoluteString)
        #expect(ours.sorted() == urls(direct, "html_url"))

        let nodes = try await graph("{ issues(first: 100, filter: {assignee: {isMe: {eq: true}}}) { nodes { url } } }")
        let expected = urls(((nodes["issues"] as? Object)?["nodes"] as? [Object]) ?? [], "url")
        let paged = try await moneta.searchLinear("", state: .all, pageSize: 1).map(\.url.absoluteString)
        #expect(expected.count > 1)
        #expect(paged.sorted() == expected)
    }
}
