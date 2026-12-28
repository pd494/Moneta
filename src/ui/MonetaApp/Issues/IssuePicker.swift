import Moneta
import SwiftUI

enum IssueLook: Int {
    case list, cards, tray

    @MainActor static let design = Design("Issues", count: 3)
    @MainActor static var current: IssueLook { IssueLook(rawValue: design.pick) ?? .list }
}

struct IssuePicker: View {
    let provider: AccountKind
    let look: IssueLook
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        Group {
            switch issueStore.status(of: provider) {
            case .loaded(let issues) where !issues.isEmpty:
                switch look {
                case .list: IssueList(issues: issues)
                case .cards: IssueCards(issues: issues)
                case .tray: IssueTray(issues: issues)
                }
            case .failed:
                notice("Couldn't load your \(provider.name) issues.", "Try again") { await issueStore.load(provider) }
            case .signedOut:
                notice("\(provider.name) needs a new sign-in.", "Sign in") { await accountStore.link(provider, with: browser) }
            default:
                EmptyView()
            }
        }
        .hotReload()
    }

    private func notice(_ text: String, _ action: String, perform: @escaping () async -> Void) -> some View {
        HStack(spacing: 8) {
            Text(text).foregroundStyle(Color.muted)
            Spacer(minLength: 0)
            Button { Task { await perform() } } label: { Text(action).foregroundStyle(Color.violetInk).frame(minHeight: 44).contentShape(.rect) }
                .buttonStyle(PressStyle())
        }
        .font(.row)
        .padding(.horizontal, TodoList.side)
        .padding(.vertical, 8)
    }
}

struct IssueHeader: View {
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text("Assigned to you").foregroundStyle(Color.muted)
            Text(count, format: .number).foregroundStyle(Color.hint)
        }
        .font(.text(13, weight: 700))
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .padding(.horizontal, TodoList.side)
        .padding(.top, 14)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .hotReload()
    }
}

struct IssueLink: View {
    let issue: (kind: Issue.Kind, id: String, url: URL)

    var body: some View {
        Link(destination: issue.url) {
            HStack(spacing: 14) {
                SourceMark(source: issue.kind.source).frame(width: 22, height: 24)
                HStack(spacing: 6) {
                    Text(issue.id).font(.rowValue).foregroundStyle(Color.cardInk).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "arrow.up.right").font(.symbol(11, weight: .bold)).foregroundStyle(Color.soft)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Open \(issue.id)")
        .hotReload()
    }
}

extension View {
    func adds(_ issue: Issue) -> some View {
        contentShape(.rect)
            .onTapGesture { todoStore.add(Todo(issue)) }
            .carries(issue)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Add \(issue.title), \(issue.detail)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { todoStore.add(Todo(issue)) }
    }

    func carries(_ issue: Issue) -> some View {
        opacity(todoStore.carried?.todo.issue?.id == issue.id ? 0.25 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { issueStore.frames[issue.id] = $0 }
            .onDisappear { issueStore.frames[issue.id] = nil }
    }

    func ownsSwipes() -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { issueStore.strip = $0 }
            .onDisappear { issueStore.strip = .zero }
    }
}
