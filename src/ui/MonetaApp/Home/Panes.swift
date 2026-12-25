import SwiftUI

@MainActor @Observable final class Panes {
    enum Tab: CGFloat, CaseIterable {
        case calendar = 0
        case todos = 1
    }

    static let settle = Animation.spring(duration: 0.42, bounce: 0.18)

    var page: CGFloat = 0
    var split: CGFloat = 0
    var isSplit = false
    var adding = false

    var opened: CGFloat { min(max(split, 0), 1) }
    var tab: Tab { page < 0.5 ? .calendar : .todos }

    func shows(_ tab: Tab) -> Bool { split > 0.5 || self.tab == tab }

    func isAway(_ tab: Tab) -> Bool { split <= 0 && page == 1 - tab.rawValue }

    func toggleSplit() {
        adding = false
        isSplit.toggle()
        withAnimation(Self.settle) { split = isSplit ? 1 : 0 }
    }

    func go(to tab: Tab) {
        if tab == .calendar { adding = false }
        guard split > 0 else {
            withAnimation(Self.settle) { page = tab.rawValue }
            return
        }
        page = tab.rawValue
        isSplit = false
        Task { withAnimation(Self.settle) { split = 0 } }
    }
}

struct PaneLayout: Layout {
    static let gap: CGFloat = 8

    var page: CGFloat
    var split: CGFloat
    let bottom: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(page, split) }
        set { (page, split) = (newValue.first, newValue.second) }
    }

    static func rest(_ height: CGFloat, bottom: CGFloat) -> CGFloat { height - bottom - TabBar.height / 2 }
    static func middle(_ height: CGFloat) -> CGFloat { height / 2 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (calendar, todos) = frames(in: bounds.size)
        for (view, frame) in zip(subviews, [calendar, todos]) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
        let bar = mix(Self.rest(bounds.height, bottom: bottom), Self.middle(bounds.height), split)
        subviews[2].place(at: CGPoint(x: bounds.midX, y: bounds.minY + bar), anchor: .center, proposal: .unspecified)
    }

    private func frames(in size: CGSize) -> (calendar: CGRect, todos: CGRect) {
        guard split > 0 else {
            return (CGRect(origin: CGPoint(x: -page * size.width, y: 0), size: size),
                    CGRect(origin: CGPoint(x: (1 - page) * size.width, y: 0), size: size))
        }
        let middle = Self.middle(size.height), half = Self.gap / 2
        if page < 0.5 {
            let seam = mix(size.height + half, middle, split)
            return (CGRect(x: 0, y: 0, width: size.width, height: seam - half),
                    CGRect(x: 0, y: seam + half, width: size.width, height: size.height - middle - half))
        }
        let seam = mix(-half, middle, split)
        return (CGRect(x: 0, y: seam - middle, width: size.width, height: middle - half),
                CGRect(x: 0, y: seam + half, width: size.width, height: max(0, size.height - seam - half)))
    }

    private func mix(_ from: CGFloat, _ to: CGFloat, _ progress: CGFloat) -> CGFloat { from + (to - from) * progress }
}
