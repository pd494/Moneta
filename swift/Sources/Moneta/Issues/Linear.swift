import Foundation

private let closedStateTypes = ["completed", "canceled", "duplicate"]
private let fields = "id identifier title url archivedAt trashed state { name type } assignee { name }"

struct LinearIssue: Decodable {
    struct State: Decodable {
        let name: String
        let type: String
    }

    struct User: Decodable {
        let name: String
    }

    struct Team: Decodable {
        struct States: Decodable {
            struct State: Decodable {
                let id: String
                let type: String
                let position: Double
            }

            let nodes: [State]
        }

        let states: States
    }

    let id: String
    let identifier: String
    let title: String
    let url: URL
    let state: State
    let assignee: User?
    let archivedAt: String?
    let trashed: Bool?
    let team: Team?

    var removal: String? { trashed == true ? "deleted" : archivedAt == nil ? nil : "archived" }

    var issue: Issue {
        Issue(
            kind: .linearIssue, id: identifier, title: title, state: removal ?? state.name,
            isOpen: removal == nil && !closedStateTypes.contains(state.type), assignee: assignee?.name, url: url)
    }
}

private struct LinearReply<Payload: Decodable>: Decodable {
    struct Failure: Decodable {
        let message: String
    }

    let data: Payload?
    let errors: [Failure]?
}

private struct LinearSearch: Decodable {
    struct Page: Decodable {
        struct Info: Decodable {
            let hasNextPage: Bool
            let endCursor: String?
        }

        let nodes: [LinearIssue]
        let pageInfo: Info
    }

    let issues: Page
}

private struct LinearOne: Decodable {
    let issue: LinearIssue
}

private struct LinearUpdate: Decodable {
    struct Result: Decodable {
        let issue: LinearIssue
    }

    let issueUpdate: Result
}

extension Moneta {
    func linear<Payload: Decodable>(_ query: String, _ variables: JSON, as type: Payload.Type) async throws -> Payload {
        let body: JSON = ["query": .string(query), "variables": variables]
        let reply = try await send(
            "POST", URL(string: "https://api.linear.app/graphql")!, bearer: accessToken(for: .linear), provider: "Linear",
            body: body, as: LinearReply<Payload>.self)
        guard reply.errors == nil, let data = reply.data else {
            let message = reply.errors?.first?.message ?? "empty response"
            throw HTTPError(message.hasPrefix("Entity not found") ? 404 : 400, message, provider: "Linear")
        }
        return data
    }

    func searchLinear(_ text: String, state: Issue.Filter, pageSize: Int = 100) async throws -> [Issue] {
        var filter: [String: JSON] = ["assignee": ["isMe": ["eq": .bool(true)]]]
        let closed = JSON.array(closedStateTypes.map { .string($0) })
        if state == .open { filter["state"] = ["type": ["nin": closed]] }
        if state == .closed { filter["state"] = ["type": ["in": closed]] }
        if !text.isEmpty { filter["searchableContent"] = ["contains": .string(text)] }
        let query = """
            query($filter: IssueFilter, $first: Int, $after: String) {
                issues(filter: $filter, first: $first, after: $after) {
                    nodes { \(fields) }
                    pageInfo { hasNextPage endCursor }
                }
            }
            """
        var found: [Issue] = []
        var after = JSON.null
        while true {
            let variables: JSON = ["filter": .object(filter), "first": .number(Double(pageSize)), "after": after]
            let page = try await linear(query, variables, as: LinearSearch.self).issues
            found += page.nodes.map(\.issue)
            guard page.pageInfo.hasNextPage, let cursor = page.pageInfo.endCursor else { return found }
            after = .string(cursor)
        }
    }

    func linearIssue(_ identifier: String, open: Bool?) async throws -> Issue {
        let query = "query($id: String!) { issue(id: $id) { \(fields) team { states { nodes { id type position } } } } }"
        let current = try await linear(query, ["id": .string(identifier)], as: LinearOne.self).issue
        let shown = current.issue
        guard let open else { return shown }
        if let removal = current.removal { throw HTTPError(removal == "deleted" ? 410 : 409, "\(identifier) is \(removal)", provider: "Linear") }
        guard shown.isOpen != open, let team = current.team else { return shown }
        let wanted = open ? "unstarted" : "completed"
        let candidates = team.states.nodes.filter { $0.type == wanted }
        guard let target = candidates.min(by: { $0.position < $1.position }) else { throw HTTPError(404, "the team has no \(wanted) state", provider: "Linear") }
        let mutation = "mutation($id: String!, $state: String!) { issueUpdate(id: $id, input: { stateId: $state }) { issue { \(fields) } } }"
        return try await linear(mutation, ["id": .string(current.id), "state": .string(target.id)], as: LinearUpdate.self).issueUpdate.issue.issue
    }
}
