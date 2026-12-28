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

    var grouping = UserDefaults.standard.string(forKey: "issueGrouping").flatMap(IssueGrouping.init) ?? .place {
        didSet { UserDefaults.standard.set(grouping.rawValue, forKey: "issueGrouping") }
    }

    private var assigned: [AccountKind: [Issue]] = fixture
    private var failed: Set<AccountKind> = []
    private var later: [String] = []
    @ObservationIgnored var frames: [String: CGRect] = [:]
    @ObservationIgnored var strip = CGRect.zero
    @ObservationIgnored private var session = 0
    private let cache = IssueCache(database)

    #if DEBUG
    private static let fixture = EventStore.fixture == nil ? [:] : IssueFixture.assigned
    #else
    private static let fixture: [AccountKind: [Issue]] = [:]
    #endif

    func grouping(for provider: AccountKind) -> IssueGrouping { IssueGrouping.choices(for: provider).contains(grouping) ? grouping : .place }

    func status(of provider: AccountKind) -> Status? {
        guard let account = accountStore.account(provider) else { return nil }
        if account.status == .needsReauth { return .signedOut }
        guard let assigned = assigned[provider] else { return failed.contains(provider) ? .failed : .loading }
        let taken = todoStore.todos.filter { IssueLook.current == .cards || todoStore.isPast($0) }
        let hidden = Set(taken.compactMap { $0.issue?.id })
        let waiting = assigned.filter { !hidden.contains($0.id) }
        let postponed = later.compactMap { id in waiting.first { $0.id == id } }
        return .loaded(waiting.filter { !later.contains($0.id) } + postponed)
    }

    func todo(at point: CGPoint) -> Todo? {
        guard let id = frames.first(where: { $0.value.contains(point) })?.key else { return nil }
        return assigned.values.joined().first { $0.id == id }.map { todoStore.todo(of: $0) ?? Todo($0) }
    }

    func load() async {
        async let github: Void = load(.github)
        async let linear: Void = load(.linear)
        _ = await (github, linear)
    }

    func load(_ provider: AccountKind) async {
        guard EventStore.fixture == nil, let account = accountStore.account(provider), account.status == .active else { return }
        let started = session
        failed.remove(provider)
        await showSaved(provider)
        do {
            let found = try await moneta.issues.assigned(in: provider)
            guard session == started, accountStore.account(provider)?.id == account.id else { return }
            assigned[provider] = found
            cache.keep(found, of: account.id)
        } catch {
            Self.log.error("Loading \(provider.rawValue) issues failed: \(error.localizedDescription)")
            if session == started { failed.insert(provider) }
        }
    }

    func showSaved() async {
        for provider in Self.providers { await showSaved(provider) }
    }

    private func showSaved(_ provider: AccountKind) async {
        guard EventStore.fixture == nil, assigned[provider] == nil, let account = accountStore.account(provider) else { return }
        let started = session
        do {
            let saved = try await cache.issues(of: account.id)
            if session == started, assigned[provider] == nil, accountStore.account(provider)?.id == account.id { assigned[provider] = saved }
        } catch {
            Self.log.error("Reading saved \(provider.rawValue) issues failed: \(error.localizedDescription)")
        }
    }

    func forget(_ account: Account) {
        assigned[account.kind] = nil
        cache.forget(account.id)
    }

    func postpone(_ issue: Issue) {
        later.removeAll { $0 == issue.id }
        later.append(issue.id)
    }

    func clear() {
        session += 1
        cache.clear()
        (assigned, failed, later, frames) = ([:], [], [], [:])
    }
}

extension Issue {
    var detail: String { described(id) }

    var shortDetail: String { described(provider == .github ? String(id.dropFirst(place.count)) : id) }

    private func described(_ id: String) -> String { state == "open" ? id : "\(id) · \(state)" }
}

extension IssueGrouping {
    func title(for provider: AccountKind) -> String {
        switch self {
        case .place: provider == .github ? "By repository" : "By team"
        case .state: "By status"
        case .kind: "By type"
        }
    }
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
