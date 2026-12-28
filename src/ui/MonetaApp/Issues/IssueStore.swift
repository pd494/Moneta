import Moneta
import SwiftUI
import os

@MainActor let issueStore = IssueStore()

@MainActor @Observable final class IssueStore {
    enum Status {
        case loading, failed, signedOut
        case loaded([Issue])
    }

    static let providers: [AccountKind] = [.github, .linear]
    private static let log = Logger(subsystem: "app.moneta.ios", category: "issues")

    private var assigned: [AccountKind: [Issue]] = fixture
    private var failed: Set<AccountKind> = []
    private var later: [String] = []
    @ObservationIgnored var frames: [String: CGRect] = [:]
    @ObservationIgnored var strip = CGRect.zero
    @ObservationIgnored private var session = 0

    #if DEBUG
    private static let fixture = EventStore.fixture == nil ? [:] : IssueFixture.assigned
    #else
    private static let fixture: [AccountKind: [Issue]] = [:]
    #endif

    func status(of provider: AccountKind) -> Status? {
        guard let account = accountStore.account(provider) else { return nil }
        if account.status == .needsReauth { return .signedOut }
        guard let assigned = assigned[provider] else { return failed.contains(provider) ? .failed : .loading }
        let taken = Set(todoStore.todos.compactMap { $0.issue?.id })
        let waiting = assigned.filter { !taken.contains($0.id) }
        let postponed = later.compactMap { id in waiting.first { $0.id == id } }
        return .loaded(waiting.filter { !later.contains($0.id) } + postponed)
    }

    func todo(at point: CGPoint) -> Todo? {
        guard let id = frames.first(where: { $0.value.contains(point) })?.key else { return nil }
        return assigned.values.joined().first { $0.id == id }.map { Todo($0) }
    }

    func load() async {
        for provider in Self.providers { await load(provider) }
    }

    func load(_ provider: AccountKind) async {
        guard EventStore.fixture == nil, accountStore.account(provider)?.status == .active else { return }
        let started = session
        failed.remove(provider)
        do {
            let found = try await moneta.issues.assigned(in: provider)
            if session == started { assigned[provider] = found }
        } catch {
            Self.log.error("Loading \(provider.rawValue) issues failed: \(error.localizedDescription)")
            if session == started { failed.insert(provider) }
        }
    }

    func postpone(_ issue: Issue) {
        later.removeAll { $0 == issue.id }
        later.append(issue.id)
    }

    func clear() {
        session += 1
        (assigned, failed, later, frames) = ([:], [], [], [:])
    }
}

extension Issue {
    var detail: String { state == "open" ? id : "\(id) · \(state)" }
}

extension Issue.Kind {
    var source: Source {
        switch self {
        case .githubIssue: .issue
        case .githubPullRequest: .pullRequest
        case .linearIssue: .linear
        }
    }
}

struct SourceMark: View {
    let source: Source
    var size: CGFloat = 16

    var body: some View {
        source.mark.fill(source.color, style: FillStyle(eoFill: true)).frame(width: size, height: size).accessibilityHidden(true)
    }
}
