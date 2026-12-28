import Foundation

public struct Issue: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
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

    public let kind: Kind
    public let id: String
    public let title: String
    public let state: String
    package let isOpen: Bool
    package let assignee: String?
    public let url: URL

    public var provider: AccountKind { kind == .linearIssue ? .linear : .github }

    public init(kind: Kind, id: String, title: String, state: String, isOpen: Bool = true, assignee: String? = nil, url: URL) {
        self.kind = kind
        self.id = id
        self.title = title
        self.state = state
        self.isOpen = isOpen
        self.assignee = assignee
        self.url = url
    }
}

public struct Issues: Sendable {
    let backend: Backend
    let github: GitHub
    let linear: Linear

    init(backend: Backend) {
        self.backend = backend
        github = GitHub(backend: backend)
        linear = Linear(backend: backend)
    }

    package func search(_ text: String, state: Issue.Filter) async throws -> [Issue] {
        let linked = Set(try await backend.accounts().map(\.kind))
        var found: [Issue] = []
        for provider in [AccountKind.github, .linear] where linked.contains(provider) {
            found += try await search(text, in: provider, state: state)
        }
        return found
    }

    public func assigned(in provider: AccountKind) async throws -> [Issue] {
        try await search("", in: provider, state: .open)
    }

    private func search(_ text: String, in provider: AccountKind, state: Issue.Filter) async throws -> [Issue] {
        guard provider == .github else { return try await linear.search(text, state: state) }
        async let issues = github.search("\(text) is:issue archived:false (author:@me OR assignee:@me)", state: state)
        async let pulls = github.search("\(text) is:pr archived:false (author:@me OR assignee:@me OR review-requested:@me)", state: state)
        return try await pulls + issues
    }

    package func issue(_ reference: Issue.Reference) async throws -> Issue {
        try await issue(reference, open: nil)
    }

    func issue(_ reference: Issue.Reference, open: Bool?) async throws -> Issue {
        switch reference {
        case .github(let repo, let number): try await github.issue(repo, number, open: open)
        case .linear(let identifier): try await linear.issue(identifier, open: open)
        }
    }
}
