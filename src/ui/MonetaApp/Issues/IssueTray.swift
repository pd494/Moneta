import Moneta
import SwiftUI

struct IssueTray: View {
    private static let widest: CGFloat = 210

    let issues: [Issue]

    var body: some View {
        VStack(spacing: 6) {
            IssueHeader(count: issues.count)
            ScrollView(.horizontal) {
                HStack(spacing: 8) { ForEach(issues, content: chip) }.padding(.horizontal, TodoList.side)
            }
            .scrollIndicators(.hidden)
            .ownsSwipes()
        }
        .padding(.bottom, 6)
        .hotReload()
    }

    private func chip(_ issue: Issue) -> some View {
        let tone = Category.provider(issue.provider.rawValue).tone
        return Button { todoStore.add(Todo(issue)) } label: {
            HStack(spacing: 8) {
                SourceMark(source: issue.kind.source, size: 14)
                Text(issue.title).font(.text(14, weight: 600)).foregroundStyle(tone.ink).lineLimit(1).frame(maxWidth: Self.widest)
                Image(systemName: "plus").font(.symbol(11, weight: .bold)).foregroundStyle(tone.ink.opacity(0.6))
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(tone.fill, in: .rect(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .carries(issue)
        .accessibilityLabel("Add \(issue.title), \(issue.detail)")
    }
}
