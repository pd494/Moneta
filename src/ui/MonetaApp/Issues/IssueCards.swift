import Moneta
import SwiftUI

struct IssueCards: View {
    private static let shown = 3
    private static let step: CGFloat = 8
    private static let far: CGFloat = 90
    private static let fast: CGFloat = 600
    private static let height: CGFloat = 148

    let issues: [Issue]
    @State private var pulled: (id: String, x: CGFloat)?
    @State private var width: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            IssueHeader(count: issues.count)
            ZStack {
                ForEach(Array(issues.prefix(Self.shown).enumerated()), id: \.element.id) { index, issue in
                    card(issue, first: index == 0)
                        .scaleEffect(1 - CGFloat(index) * 0.05, anchor: .bottom)
                        .offset(x: offset(of: issue), y: CGFloat(index) * Self.step)
                        .zIndex(Double(-index))
                        .transition(.opacity)
                        .allowsHitTesting(index == 0)
                        .accessibilityHidden(index > 0)
                }
            }
            .padding(.horizontal, TodoList.side)
            .padding(.bottom, CGFloat(min(issues.count, Self.shown) - 1) * Self.step + 10)
            .ownsSwipes()
            .gesture(Pan(axis: .horizontal, begins: { _ in todoStore.carried == nil }) { pull($0, moved: $1, speed: $2) })
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .onChange(of: issues.first?.id) { pulled = nil }
        .sensoryFeedback(.selection, trigger: issues.first.map(aim) ?? 0) { _, aim in aim != 0 }
        .hotReload()
    }

    private func offset(of issue: Issue) -> CGFloat {
        guard let pulled, pulled.id == issue.id else { return 0 }
        return pulled.x
    }

    private func aim(of issue: Issue) -> Int {
        let x = offset(of: issue)
        return abs(x) > Self.far ? (x > 0 ? 1 : -1) : 0
    }

    private func card(_ issue: Issue, first: Bool) -> some View {
        let side = aim(of: issue)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    SourceMark(source: issue.kind.source, size: 14)
                    Text(issue.detail).font(.text(13, weight: 600)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                }
                Text(issue.title).font(.text(18, weight: 600)).foregroundStyle(Color.cardInk).lineLimit(2)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opens(issue)
            HStack {
                if issues.count > 1 {
                    Button { leave(issue, by: -1) } label: { Text("Later").pill(side < 0 ? .white : .chipInk, fill: side < 0 ? .muted : .chipFill) }
                }
                Spacer(minLength: 0)
                Button { leave(issue, by: 1) } label: { Text("Add to-do").pill(side > 0 ? .white : .violetInk, fill: side > 0 ? .violet : .violet.opacity(0.1)) }
            }
            .buttonStyle(PressStyle())
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height * max(1, textSize.scale))
        .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.raised).shadow(color: .black.opacity(0.08), radius: 8, y: 3) }
        .carries(issue, when: first)
    }

    private func pull(_ state: UIGestureRecognizer.State, moved: CGFloat, speed: CGFloat) {
        guard let issue = issues.first else { return }
        switch state {
        case .began, .changed:
            pulled = (issue.id, issues.count > 1 || moved > 0 ? moved : moved / 4)
        case .ended where moved > Self.far || speed > Self.fast:
            leave(issue, by: 1)
        case .ended where issues.count > 1 && (moved < -Self.far || speed < -Self.fast):
            leave(issue, by: -1)
        default:
            withAnimation(.settle) { pulled = nil }
        }
    }

    private func leave(_ issue: Issue, by side: CGFloat) {
        guard !reduceMotion else { return settle(issue, by: side) }
        withAnimation(.fade) { pulled = (issue.id, side * (width + 40)) } completion: { settle(issue, by: side) }
    }

    private func settle(_ issue: Issue, by side: CGFloat) {
        if side > 0 { return todoStore.add(Todo(issue)) }
        withAnimation(.settle) {
            issueStore.postpone(issue)
            pulled = nil
        }
    }
}
