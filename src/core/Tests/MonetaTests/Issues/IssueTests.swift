import Foundation
import Testing

@testable import Moneta

@Test(arguments: [
    ("pd494/Moneta#12", "github pd494/Moneta 12"),
    ("my-org/my.repo_x#7", "github my-org/my.repo_x 7"),
    ("https://github.com/pd494/Moneta/issues/12", "github pd494/Moneta 12"),
    ("https://github.com/pd494/Moneta/pull/3#issuecomment-1", "github pd494/Moneta 3"),
    ("https://www.github.com/pd494/Moneta/issues/12", "github pd494/Moneta 12"),
    ("HTTPS://GitHub.COM/pd494/Moneta/pull/3", "github pd494/Moneta 3"),
    ("https://WWW.Linear.App/monetapro/issue/MON-75", "linear MON-75"),
    ("ENG-42", "linear ENG-42"),
    ("eng-42", "linear eng-42"),
    ("https://linear.app/monetapro/issue/MON-75/improve-onboarding", "linear MON-75"),
])
func referenceNamesTheIssue(text: String, expected: String) throws {
    let reference = try #require(Issue.Reference(argument: text))
    switch reference {
    case .github(let repo, let number): #expect("github \(repo) \(number)" == expected)
    case .linear(let identifier): #expect("linear \(identifier)" == expected)
    }
}

@Test(arguments: [
    "https://gitlab.com/pd494/Moneta/issues/12",
    "https://github.com/pd494/Moneta",
    "https://github.com/pd494/Moneta/issues/abc",
    "https://linear.app/monetapro/projects/MON-75",
    "pd494/Moneta",
    "pd494/Moneta#",
    "ENG42",
    "ENG-",
    "42",
    "",
])
func referenceRejectsOtherText(text: String) {
    #expect(Issue.Reference(argument: text) == nil)
}

@Test(arguments: [
    (#""state":"open""#, "open", true),
    (#""state":"open","draft":false,"pull_request":{"merged_at":null}"#, "open", true),
    (#""state":"open","draft":true,"pull_request":{"merged_at":null}"#, "draft", true),
    (#""state":"closed""#, "closed", false),
    (#""state":"closed","draft":false,"pull_request":{"merged_at":null}"#, "closed", false),
    (#""state":"closed","draft":true,"pull_request":{"merged_at":null}"#, "closed", false),
    (#""state":"closed","draft":false,"pull_request":{"merged_at":"2026-12-10T03:27:12Z"}"#, "merged", false),
])
func githubStateShowsDraftAndMerged(fields: String, state: String, isOpen: Bool) throws {
    let json = #"{"number":1,"title":"t","html_url":"https://github.com/a/b/issues/1","repository_url":"https://api.github.com/repos/a/b",\#(fields)}"#
    let issue = try JSONDecoder().decode(GitHubIssue.self, from: Data(json.utf8)).issue
    #expect(issue.state == state)
    #expect(issue.isOpen == isOpen)
}

@Test(arguments: [
    (#""state":{"name":"Todo","type":"unstarted"}"#, "Todo", true),
    (#""state":{"name":"Done","type":"completed"}"#, "Done", false),
    (#""state":{"name":"Todo","type":"unstarted"},"archivedAt":null,"trashed":false"#, "Todo", true),
    (#""state":{"name":"Todo","type":"unstarted"},"archivedAt":"2026-12-10T03:27:12.123Z","trashed":false"#, "archived", false),
    (#""state":{"name":"Done","type":"completed"},"archivedAt":"2026-12-10T03:27:12.123Z","trashed":false"#, "archived", false),
    (#""state":{"name":"Todo","type":"unstarted"},"archivedAt":"2026-12-10T03:27:12.123Z","trashed":true"#, "deleted", false),
    (#""state":{"name":"Todo","type":"unstarted"},"trashed":true"#, "deleted", false),
])
func linearStateShowsArchivedAndDeleted(fields: String, state: String, isOpen: Bool) throws {
    let json = #"{"id":"u","identifier":"MON-1","title":"t","url":"https://linear.app/x/issue/MON-1",\#(fields)}"#
    let issue = try JSONDecoder().decode(LinearIssue.self, from: Data(json.utf8)).issue
    #expect(issue.state == state)
    #expect(issue.isOpen == isOpen)
}

@Test func errorNamesItsProvider() {
    #expect(HTTPError(401, "Bad credentials", provider: "GitHub").errorDescription == "GitHub: 401 Bad credentials")
    #expect(HTTPError(404, "Not Found", reason: "notFound", provider: "Google").errorDescription == "Google: 404 notFound: Not Found")
    #expect(HTTPError(401, "signed out").errorDescription == "401 signed out")
}

@Test(arguments: [(82, "issues", "", true), (97, "pull", #","pull_request":{"merged_at":null}"#, false)])
func aGitHubIssueBecomesATodoThatLinksBack(number: Int, path: String, fields: String, isIssue: Bool) throws {
    let link = "https://github.com/example/app/\(path)/\(number)"
    let json = #"{"number":\#(number),"title":"Fix sync","state":"open","html_url":"\#(link)","repository_url":"https://api.github.com/repos/example/app"\#(fields)}"#
    let todo = Todo(try JSONDecoder().decode(GitHubIssue.self, from: Data(json.utf8)).issue)
    #expect(todo.title == "Fix sync")
    #expect(todo.listId == "inbox")
    #expect(todo.provider == "github")
    let issue = try #require(todo.issue)
    #expect(issue.kind == (isIssue ? .githubIssue : .githubPullRequest))
    #expect(issue.id == "example/app#\(number)")
    #expect(issue.url.absoluteString == link)
}

@Test func aPlainTodoHasNoIssue() {
    #expect(Todo(title: "Water the plants").issue == nil)
}
