import Moneta
import SwiftUI

struct IssueTray: View {
    private static let widest: CGFloat = 210

    let issues: [Issue]

    var body: some View {
        VStack(spacing: 6) {
            IssueHeader(count: issues.count)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) { ForEach(issues, content: chip) }.frame(height: 44).padding(.horizontal, TodoList.side)
            }
            .scrollIndicators(.hidden)
            .ownsSwipes()
        }
        .padding(.bottom, 6)
        .hotReload()
    }

    private func chip(_ issue: Issue) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                SourceMark(source: issue.kind.source, size: 14)
                Text(issue.title).font(.text(14, weight: 600)).foregroundStyle(Color.cardInk).lineLimit(1).frame(maxWidth: Self.widest)
            }
            .frame(height: 44)
            .opens(issue)
            IssueButton(issue: issue)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .background(Color.chipFill, in: .rect(cornerRadius: 13, style: .continuous))
        .carries(issue)
    }
}
