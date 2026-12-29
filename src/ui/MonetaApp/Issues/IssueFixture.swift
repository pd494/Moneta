#if DEBUG
import Foundation
import Moneta

enum IssueFixture {
    private static let data = UserDefaults.standard.string(forKey: "issues") ?? "NO"

    static let assigned: [AccountKind: [Issue]] = switch data {
    case "NO", "expired", "zoom": [:]
    case "empty": [.linear: [], .github: []]
    case "one": [.linear: Array(linear.prefix(1)), .github: Array(github.prefix(1))]
    case "worst": [.linear: worstLinear, .github: worstGitHub]
    case "many": [.linear: (1...1284).map { issue("MON-\($0)", "Fix sync \($0)", "Todo") }]
    default: [.linear: linear, .github: github]
    }

    static let accounts: [[String: String]] = switch data {
    case "NO": []
    case "zoom": [["id": "zoom", "kind": "zoom", "email": "me@example.com", "status": "active"]]
    case "worst": linked("northwind-industries-platform-infrastr", "bartholomew.fitzgerald@northwind-industries-holdings.example.com")
    case "expired": linked("example", "me@example.com", status: "needsReauth")
    default: linked("example", "me@example.com")
    }

    private static let linear = [
        issue("MON-14", "Show an empty state in the agenda", "Todo"),
        issue("MON-22", "Ship repeat rules for events that move across a clock change and keep every exception", "In Progress"),
        issue("MON-31", "Plan the offsite", "Backlog"),
        issue("MON-40", "Fix sync", "Todo"),
    ]

    private static let github = [
        issue("example/app", 82, "Calendar loses its place after a time zone change"),
        issue("example/app", 97, "Review the onboarding copy", "draft", pull: true),
        issue("example/app", 104, "Dark mode flickers"),
    ]

    private static let worstLinear = [
        issue("INFRA-10482", String(repeating: "Repeating events lose their guests after a time zone change on phones that were offline ", count: 3).prefix(255).description, "Waiting for customer confirmation"),
        issue("A-1", "J", "Todo"),
        issue("MON-7", "BenachrichtigungseinstellungenSynchronisierungsfehlerbehebung", "In Progress"),
        issue("MON-8", "👩🏽‍💻 Sửa lỗi đồng bộ lịch cho Đặng Thị Ngọc Hân", "Todo"),
        issue("MON-9", "إصلاح مزامنة التقويم (iOS)", "Todo"),
        issue("MON-10", "<b>Fix</b> &amp; **sync**\nsecond line", "Todo"),
    ]

    private static let worstGitHub = [
        issue("northwind-industries-holdings/customer-onboarding-platform-infrastructure", 12845, "Bump https://example.com/workspaces/acme/projects/q3-launch/docs/9f8e7d6c5b4a?tab=comments from 1.0.0 to 2.0.0", "draft", pull: true),
        issue("a/b", 1, "J"),
        issue("example/app", 104, "Dark mode flickers"),
    ]

    private static func linked(_ github: String, _ linear: String, status: String = "active") -> [[String: String]] {
        [("github", github), ("linear", linear)].map { ["id": $0, "kind": $0, "email": $1, "status": status] }
    }

    private static func issue(_ id: String, _ title: String, _ state: String) -> Issue {
        Issue(kind: .linearIssue, id: id, title: title, state: state, url: URL(string: "https://linear.app/example/issue/\(id)")!)
    }

    private static func issue(_ repo: String, _ number: Int, _ title: String, _ state: String = "open", pull: Bool = false) -> Issue {
        let url = URL(string: "https://github.com/\(repo)/\(pull ? "pull" : "issues")/\(number)")!
        return Issue(kind: pull ? .githubPullRequest : .githubIssue, id: "\(repo)#\(number)", title: title, state: state, url: url)
    }
}
#endif
