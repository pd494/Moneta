import Moneta
import SwiftUI

struct IssuePicker: View {
    let provider: AccountKind
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        switch issueStore.status(of: provider) {
        case .loaded(let issues) where !issues.isEmpty:
            IssueList(issues: issues)
        case .failed:
            notice("Couldn't load your \(provider.name) issues.", "Try again") { await issueStore.load(provider) }
        case .signedOut:
            notice("\(provider.name) needs a new sign-in.", "Sign in") { await accountStore.link(provider, with: browser) }
        default:
            EmptyView()
        }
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
        .hotReload()
    }
}

struct IssueHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.text(14, weight: 700))
            .foregroundStyle(Color.cardInk)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: TodoHeader.height)
            .padding(.horizontal, TodoList.side)
            .accessibilityAddTraits(.isHeader)
            .hotReload()
    }
}

struct IssueLink: View {
    let issue: (kind: Issue.Kind, id: String, url: URL)

    private var name: String { String(issue.id.split(separator: "/").last ?? "").replacing("#", with: " #") }

    var body: some View {
        Link(destination: issue.url) {
            HStack(spacing: 14) {
                SourceMark(source: issue.kind.source).frame(width: 22, height: 24)
                HStack(spacing: 6) {
                    Text(name).font(.rowValue).foregroundStyle(Color.cardInk).lineLimit(1).truncationMode(.middle)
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

struct IssueButton: View {
    let issue: Issue

    var body: some View {
        let todo = todoStore.todo(of: issue)
        Button { if let todo { todoStore.opened = todo } else { todoStore.add(Todo(issue)) } } label: {
            Group {
                if let todo, todo.due != nil || eventStore.drawn.blocks[todo.id] != nil {
                    TodoTime(todo: todo)
                } else {
                    Image(systemName: todo == nil ? "plus" : "calendar")
                        .font(.symbol(12, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(Color.violetInk)
                        .frame(width: 28, height: 28)
                        .background(todo == nil ? Color.violetWash : .clear, in: .circle)
                }
            }
            .frame(minHeight: 44)
            .padding(.leading, 10)
            .padding(.trailing, TodoList.side)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(todo == nil ? "Add \(issue.title) to to-dos" : "Schedule \(issue.title)")
        .hotReload()
    }
}

private struct OpensIssue: ViewModifier {
    let issue: Issue
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .onTapGesture { openURL(issue.url) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Open \(issue.title), \(issue.detail)")
            .accessibilityAddTraits(.isLink)
            .accessibilityAction { openURL(issue.url) }
    }
}

extension View {
    func opens(_ issue: Issue) -> some View { modifier(OpensIssue(issue: issue)) }

    func carries(_ issue: Issue) -> some View {
        opacity(todoStore.carried?.todo.issue?.id == issue.id ? 0.25 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { issueStore.frames[issue.id] = $0 }
            .onDisappear { issueStore.frames[issue.id] = nil }
    }
}
