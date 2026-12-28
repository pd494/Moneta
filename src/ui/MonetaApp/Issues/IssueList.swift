import Moneta
import SwiftUI

struct IssueList: View {
    let issues: [Issue]

    var body: some View {
        IssueHeader(count: issues.count)
        ForEach(issues) { IssueRow(issue: $0) }
    }
}

private struct IssueRow: View {
    let issue: Issue

    var body: some View {
        Button { todoStore.add(Todo(issue)) } label: {
            HStack(spacing: 12) {
                SourceMark(source: issue.kind.source).frame(width: TodoList.box)
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue.title).font(.text(16, weight: 500)).foregroundStyle(Color.cardInk).multilineTextAlignment(.leading)
                    Text(issue.detail).font(.text(13, weight: 500)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "plus")
                    .font(.symbol(12, weight: .bold))
                    .foregroundStyle(Color.violet)
                    .frame(width: 28, height: 28)
                    .background(Color.violet.opacity(0.1), in: .circle)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, TodoList.side)
            .frame(minHeight: TodoList.row)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .bottom) { Color.gridLine.frame(height: 1).padding(.leading, TodoList.side + TodoList.box + 12) }
        .carries(issue)
        .accessibilityLabel("Add \(issue.title), \(issue.detail)")
        .hotReload()
    }
}
