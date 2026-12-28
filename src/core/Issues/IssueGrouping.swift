import Foundation

public enum IssueGrouping: String, Sendable {
    case place, state, kind

    public struct Group: Equatable, Identifiable, Sendable {
        public let id: String
        public let issues: [Issue]
    }

    public static func choices(for provider: AccountKind) -> [Self] { provider == .github ? [.place, .state, .kind] : [.place, .state] }

    public func groups(of issues: [Issue]) -> [Group] {
        let names = issues.map(name(of:))
        let found = Dictionary(grouping: zip(names, issues), by: \.0)
        var order: [String] = []
        for name in names where !order.contains(name) { order.append(name) }
        if self == .place { order.sort { $0.localizedStandardCompare($1) == .orderedAscending } }
        return order.map { name in Group(id: name, issues: found[name, default: []].map(\.1)) }
    }

    private func name(of issue: Issue) -> String {
        switch self {
        case .place: issue.place
        case .state: issue.state.prefix(1).uppercased() + issue.state.dropFirst()
        case .kind: issue.kind == .githubPullRequest ? "Pull requests" : "Issues"
        }
    }
}

extension Issue {
    public var place: String { String(id[..<(id.lastIndex(of: provider == .github ? "#" : "-") ?? id.endIndex)]) }
}
