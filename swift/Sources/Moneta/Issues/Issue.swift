import Foundation

package struct Issue: Encodable {
    package enum Kind: String, Encodable {
        case githubIssue, githubPullRequest, linearIssue
    }

    package enum Filter: String {
        case open, closed, all
    }

    package enum Reference {
        case github(repo: String, number: Int)
        case linear(identifier: String)

        package init?(argument text: String) {
            if let url = URL(string: text), let host = url.host()?.lowercased().trimmingPrefix("www.") {
                let parts = Array(url.pathComponents.dropFirst())
                if host == "github.com", parts.count >= 4, ["issues", "pull"].contains(parts[2]),
                    let number = Int(parts[3])
                {
                    self = .github(repo: "\(parts[0])/\(parts[1])", number: number)
                } else if host == "linear.app", parts.count >= 3, parts[1] == "issue" {
                    self = .linear(identifier: parts[2])
                } else {
                    return nil
                }
            } else if let match = text.wholeMatch(of: /([\w.-]+\/[\w.-]+)#(\d+)/), let number = Int(match.2) {
                self = .github(repo: String(match.1), number: number)
            } else if text.wholeMatch(of: /[A-Za-z][A-Za-z0-9]*-\d+/) != nil {
                self = .linear(identifier: text)
            } else {
                return nil
            }
        }
    }

    package let kind: Kind
    package let id: String
    package let title: String
    package let state: String
    package let isOpen: Bool
    package let assignee: String?
    package let url: URL
}

extension Moneta {
    package func searchIssues(_ text: String, state: Issue.Filter) async throws -> [Issue] {
        let linked = Set(try await accounts().map(\.kind))
        var found: [Issue] = []
        if linked.contains(.github) {
            let github = try await searchGitHub("\(text) assignee:@me", state: state)
                + searchGitHub("\(text) is:pr review-requested:@me", state: state)
            var seen = Set<URL>()
            found = github.filter { seen.insert($0.url).inserted }
        }
        if linked.contains(.linear) { found += try await searchLinear(text, state: state) }
        return found
    }

    package func issue(_ reference: Issue.Reference, open: Bool? = nil) async throws -> Issue {
        let issue = try await fetchIssue(reference, open: open)
        if let open, let todo = try await todo(of: issue), (todo.completedAt != nil) == open {
            _ = try await editTodo(todo.id) { $0.completedAt = open ? nil : .now }
        }
        return issue
    }

    func fetchIssue(_ reference: Issue.Reference, open: Bool?) async throws -> Issue {
        switch reference {
        case .github(let repo, let number): try await githubIssue(repo, number, open: open)
        case .linear(let identifier): try await linearIssue(identifier, open: open)
        }
    }
}
