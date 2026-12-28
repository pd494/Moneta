import Foundation

struct GitHubIssue: Decodable {
    struct User: Decodable {
        let login: String
    }

    let number: Int
    let title: String
    let state: String
    let htmlURL: URL
    let repositoryURL: URL
    let assignee: User?
    let draft: Bool?
    let pullRequest: JSON?

    enum CodingKeys: String, CodingKey {
        case number, title, state, draft, assignee
        case htmlURL = "html_url"
        case repositoryURL = "repository_url"
        case pullRequest = "pull_request"
    }

    var issue: Issue {
        let repo = repositoryURL.pathComponents.suffix(2).joined(separator: "/")
        var shown = state
        if state == "open", draft == true { shown = "draft" }
        if state == "closed", pullRequest?["merged_at"]?.string != nil { shown = "merged" }
        return Issue(
            kind: pullRequest == nil ? .githubIssue : .githubPullRequest, id: "\(repo)#\(number)", title: title, state: shown,
            isOpen: state == "open", assignee: assignee?.login, url: htmlURL)
    }
}

private struct GitHubSearch: Decodable {
    let items: [GitHubIssue]
}

struct GitHub: Sendable {
    let backend: Backend

    func search(_ query: String, state: Issue.Filter) async throws -> [Issue] {
        let q = state == .all ? query : "\(query) is:\(state.rawValue)"
        var found: [Issue] = []
        var page = 1
        while true {
            let reply = try await request(
                "GET", "search/issues", query: ["q": q, "advanced_search": "true", "per_page": "100", "page": String(page), "sort": "updated"],
                as: GitHubSearch.self)
            found += reply.items.map(\.issue)
            if reply.items.count < 100 || page == 10 { return found }
            page += 1
        }
    }

    func issue(_ repo: String, _ number: Int, open: Bool?) async throws -> Issue {
        let path = "repos/\(repo.split(separator: "/").map { segment(String($0)) }.joined(separator: "/"))/issues/\(number)"
        let current = try await request("GET", path, as: GitHubIssue.self).issue
        guard let open, current.isOpen != open else { return current }
        return try await request("PATCH", path, body: ["state": .string(open ? "open" : "closed")], as: GitHubIssue.self).issue
    }

    private func request<T: Decodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil, as type: T.Type
    ) async throws -> T {
        guard let url = URL(string: "https://api.github.com/" + path) else { throw HTTPError(400, "cannot build a GitHub URL from \(path)") }
        return try await send(method, url, query: query, bearer: backend.accessToken(for: .github), provider: "GitHub", body: body, as: type)
    }
}
