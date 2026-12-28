import SwiftUI

@MainActor @Observable final class Panes {
    enum Tab: CGFloat, CaseIterable {
        case calendar = 0
        case todos = 1

        var other: Tab { self == .calendar ? .todos : .calendar }
        var title: String { self == .calendar ? "Calendar" : "To-dos" }
    }

    static let settle = Animation.spring(duration: 0.36, bounce: 0.08)
    static let headroom: CGFloat = 8
    static let lowest: CGFloat = 0.22

    var page: CGFloat = 0
    var split: CGFloat = 0
    private(set) var isSplit = false
    var adding = false
    var naming = false
    @ObservationIgnored private var resting: CGFloat?

    var tab: Tab { page < 0.5 ? .calendar : .todos }
    var opened: CGFloat { min(max(split * 10, 0), 1) }

    func shows(_ tab: Tab) -> Bool { opened > 0.5 || self.tab == tab }

    func isAway(_ tab: Tab) -> Bool { split <= 0 && page == tab.other.rawValue }

    func inset(_ tab: Tab, top: CGFloat) -> CGFloat {
        tab == self.tab ? top : top + (Self.headroom - top) * opened
    }

    func begin() {
        (adding, naming) = (false, false)
        resting = nil
    }

    func release(toward aim: CGFloat, highest: CGFloat) {
        isSplit = aim >= Self.lowest
        split = isSplit ? min(max(split, Self.lowest), highest) : 0
    }

    func lift(to height: CGFloat) {
        guard isSplit, adding || naming, tab == .calendar, height > split else { return }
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
        Task { withAnimation(Self.settle) { page = tab.rawValue } }
    }
}

enum Divider: Int {
    case band, next, sheet

    @MainActor static let design = Design("Divider", count: 3)
    @MainActor static var current: Divider { Divider(rawValue: design.pick) ?? .band }

    var seam: CGFloat { self == .sheet ? 0 : 32 }
    var tuck: CGFloat { self == .sheet ? 28 : 0 }
}

struct PaneLayout: Layout {
    private static let shortest: CGFloat = 160
    private static let closest: CGFloat = 124
    private static let reveal: CGFloat = 120

    var page: CGFloat
    var split: CGFloat
    let divider: Divider
    let insets: EdgeInsets

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(page, split) }
        set { (page, split) = (newValue.first, newValue.second) }
    }

    private static func foot(_ insets: EdgeInsets) -> CGFloat { max(insets.bottom, 12) }

    static func travel(_ height: CGFloat, insets: EdgeInsets) -> CGFloat {
        height - foot(insets) - insets.top - TabBar.height - TabBar.grabber
    }

    static func highest(_ travel: CGFloat) -> CGFloat { 1 - closest / travel }

    static func split(showing shown: CGFloat, of height: CGFloat, divider: Divider, insets: EdgeInsets) -> CGFloat {
        let travel = Self.travel(height, insets: insets)
        return min((shown + divider.seam / 2 - foot(insets) - TabBar.height / 2) / travel, highest(travel))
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
        subviews[2].place(at: CGPoint(x: bounds.midX, y: bounds.minY + rest - raised), anchor: .center, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }

    private func frames(in size: CGSize, bar: CGFloat, raised: CGFloat) -> [CGRect] {
        guard split > 0 else {
            return [CGRect(origin: CGPoint(x: -page * size.width, y: 0), size: size),
                    CGRect(origin: CGPoint(x: (1 - page) * size.width, y: 0), size: size)]
        }
        let half = divider.seam / 2 * min(split * 10, 1)
        let hidden = (size.height + half - bar - raised) * (1 - min(raised / Self.reveal, 1))
        let seam = bar + hidden
        let above = max(seam - half, Self.shortest), below = max(size.height - seam - half, Self.shortest)
        let upper = CGRect(x: 0, y: seam - half - above, width: size.width, height: above + divider.tuck)
        let lower = CGRect(x: 0, y: seam + half, width: size.width, height: below)
        return page < 0.5 ? [upper, lower] : [lower, upper]
    }
}
