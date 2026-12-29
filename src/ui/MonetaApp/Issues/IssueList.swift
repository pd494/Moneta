import Moneta
import SwiftUI

struct IssueList: View {
    let issues: [Issue]

    var body: some View {
        let grouping = issues.first.map { issueStore.grouping(for: $0.provider) } ?? .place
        ForEach(grouping.groups(of: issues)) { group in
            IssueHeader(title: group.id)
            ForEach(group.issues) { IssueRow(issue: $0, place: grouping == .place ? nil : $0.place) }
        }
    }
}

private struct IssueRow: View {
    let issue: Issue
    let place: String?

    var body: some View {
        HStack(spacing: 0) {
            RowLine(title: issue.title) {
                SourceMark(source: issue.kind.source).rowMark()
            } trailing: {
                if let place, let name = place.split(separator: "/").last {
                    Text(name).font(.text(13, weight: 500)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle).frame(maxWidth: 100, alignment: .trailing)
                }
            }
            .opens(issue)
            IssueButton(issue: issue)
        }
        .carries(issue)
        .hotReload()
    }
}
