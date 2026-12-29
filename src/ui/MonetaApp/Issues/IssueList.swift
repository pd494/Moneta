import Moneta
import SwiftUI

struct IssueList: View {
    let issues: [Issue]

    var body: some View {
        let grouping = issues.first.map { issueStore.grouping(for: $0.provider) } ?? .place
        ForEach(grouping.groups(of: issues)) { group in
            IssueHeader(title: group.id, count: group.issues.count)
            ForEach(group.issues) { IssueRow(issue: $0, detail: grouping == .place ? $0.shortDetail : $0.detail) }
        }
    }
}

private struct IssueRow: View {
    let issue: Issue
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                SourceMark(source: issue.kind.source).frame(width: TodoList.box)
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue.title).font(.text(16, weight: 650)).foregroundStyle(Color.cardInk).multilineTextAlignment(.leading)
                    Text(detail).font(.text(13, weight: 500)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .frame(minHeight: TodoList.row)
            .opens(issue)
            IssueButton(issue: issue)
        }
        .padding(.horizontal, TodoList.side)
        .carries(issue)
        .hotReload()
    }
}
