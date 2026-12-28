import SwiftUI

@MainActor @Observable final class Panes {
    enum Tab: CGFloat, CaseIterable {
        case calendar = 0
        case todos = 1

        var other: Tab { self == .calendar ? .todos : .calendar }
        var title: String { self == .calendar ? "Calendar" : "To-dos" }
    }

    static let settle = Animation.spring(duration: 0.36, bounce: 0.08)
    static let underBar: CGFloat = 28
    static let lowest: CGFloat = 0.22

    var page: CGFloat = 0
    var split: CGFloat = 0
    private(set) var fill: CGFloat = 0
    private(set) var isSplit = false
    var adding = false
    var naming = false
    @ObservationIgnored private var resting: CGFloat?

    var upper: Tab { page < 0.5 ? .calendar : .todos }
    var tab: Tab { fill > 0.5 ? upper.other : upper }
    var opened: CGFloat { min(max(split * 10, 0), 1) * (1 - fill) }

    func shows(_ tab: Tab) -> Bool { opened > 0.5 || self.tab == tab }

    func isAway(_ tab: Tab) -> Bool { fill == 1 ? tab == upper : split <= 0 && page == tab.other.rawValue }

    func inset(_ tab: Tab, top: CGFloat) -> CGFloat {
        tab == upper ? top : top + (Self.underBar - top) * opened
    }

    func begin() {
        (adding, naming) = (false, false)
        resting = nil
        unfill()
    }

    private func unfill() {
        guard fill == 1 else { return }
        page = upper.other.rawValue
        split = 0
        fill = 0
    }

    func release(toward aim: CGFloat, edge: CGFloat) {
        isSplit = aim >= Self.lowest && aim <= 1 - edge
        if isSplit {
            split = min(max(split, Self.lowest), 1 - edge)
        } else if aim < Self.lowest {
            split = 0
        } else {
            fill = 1
        }
    }

    func lift(to height: CGFloat) {
        guard isSplit, adding || naming, upper == .calendar, height > split else { return }
        resting = resting ?? split
        split = height
    }

    func lower() {
        guard let resting else { return }
        self.resting = nil
        split = resting
    }

    func toggleSplit() {
        begin()
        isSplit.toggle()
        Task { withAnimation(Self.settle) { split = isSplit ? 0.5 : 0 } }
    }

    func go(to tab: Tab) {
        guard !isSplit else { return }
        if tab == .calendar { (adding, naming) = (false, false) }
        unfill()
        Task { withAnimation(Self.settle) { page = tab.rawValue } }
    }
}

struct PaneLayout: Layout {
    private static let gap: CGFloat = 8
    private static let shortest: CGFloat = 160
    private static let reveal: CGFloat = 120
    private static let highest: CGFloat = 0.85

    var page: CGFloat
    var split: CGFloat
    var fill: CGFloat
    let insets: EdgeInsets

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(page, AnimatablePair(split, fill)) }
        set { (page, split, fill) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    private static func foot(_ insets: EdgeInsets) -> CGFloat { max(insets.bottom, 12) }

    static func travel(_ height: CGFloat, insets: EdgeInsets) -> CGFloat {
        height - foot(insets) - insets.top - TabBar.height - TabBar.grabber
    }

    static func split(showing shown: CGFloat, of height: CGFloat, insets: EdgeInsets) -> CGFloat {
        min((shown + gap / 2 - foot(insets) - TabBar.height / 2) / travel(height, insets: insets), highest)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let raised = split * Self.travel(bounds.height, insets: insets)
        let rest = bounds.height - Self.foot(insets) - TabBar.height / 2
        for (view, frame) in zip(subviews, frames(in: bounds.size, bar: rest - raised, raised: raised)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
        subviews[2].place(at: CGPoint(x: bounds.midX, y: bounds.minY + rest - raised * (1 - fill)), anchor: .center, proposal: .unspecified)
    }

    private func frames(in size: CGSize, bar: CGFloat, raised: CGFloat) -> [CGRect] {
        guard split > 0 else {
            return [CGRect(origin: CGPoint(x: -page * size.width, y: 0), size: size),
                    CGRect(origin: CGPoint(x: (1 - page) * size.width, y: 0), size: size)]
        }
        let half = Self.gap / 2
        let hidden = (size.height + half - bar - raised) * (1 - min(raised / Self.reveal, 1))
        let seam = max((bar + hidden) * (1 - fill) - half * fill, -half)
        let above = max(seam - half, Self.shortest), below = max(size.height - seam - half, Self.shortest)
        let upper = CGRect(x: 0, y: seam - half - above, width: size.width, height: above)
        let lower = CGRect(x: 0, y: seam + half, width: size.width, height: below)
        return page < 0.5 ? [upper, lower] : [lower, upper]
    }
}
