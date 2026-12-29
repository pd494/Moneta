import SwiftUI

@MainActor @Observable final class Panes {
    enum Tab: CGFloat, CaseIterable {
        case calendar = 0
        case todos = 1

        var other: Tab { self == .calendar ? .todos : .calendar }
        var title: String { self == .calendar ? "Calendar" : "To-dos" }
    }

    private struct Place {
        let page: CGFloat
        let split: CGFloat
        let isSplit: Bool
    }

    static let headroom: CGFloat = 8
    nonisolated static let lowest: CGFloat = 0.22
    private nonisolated static let gone: CGFloat = 0.04
    private nonisolated static let whole: CGFloat = 0.12

    var page: CGFloat = 0
    var split: CGFloat = 0
    private(set) var isSplit = false
    var adding = false
    var naming = false
    var pulling = false
    @ObservationIgnored var sorting = false
    private(set) var returns = 0
    @ObservationIgnored private var resting: CGFloat?
    @ObservationIgnored private var small: Place?
    @ObservationIgnored @AppStorage("roomyClosed") private var staysClosed = false

    var tab: Tab { page < 0.5 ? .calendar : .todos }
    var opened: CGFloat { Self.opened(split) }

    nonisolated static func opened(_ split: CGFloat) -> CGFloat { min(max((split - gone) / (whole - gone), 0), 1) }

    func shows(_ tab: Tab) -> Bool { opened > 0.5 || self.tab == tab }

    func isAway(_ tab: Tab) -> Bool { split <= 0 && page == tab.other.rawValue }

    func squeeze(in space: PaneSpace) -> CGFloat { space.beside ? 0 : opened }

    func inset(_ tab: Tab, in space: PaneSpace) -> CGFloat {
        tab == self.tab ? space.top : space.top + (Self.headroom - space.top) * squeeze(in: space)
    }

    func begin() {
        (adding, naming) = (false, false)
        resting = nil
    }

    func release(toward aim: CGFloat, within limits: ClosedRange<CGFloat>) {
        isSplit = aim >= Self.lowest
        split = isSplit ? min(max(split, limits.lowerBound), limits.upperBound) : 0
        remember()
    }

    func fit(_ space: PaneSpace) {
        let held = resting ?? split
        (resting, pulling) = (nil, false)
        guard space.roomy else {
            guard let small else { return }
            self.small = nil
            page = isSplit ? small.page : page
            (split, isSplit) = (small.split, small.isSplit)
            return
        }
        if small == nil {
            small = Place(page: page, split: held, isSplit: isSplit)
            isSplit = !staysClosed
            if isSplit { page = Tab.calendar.rawValue }
        }
        split = isSplit ? space.center : 0
    }

    func fold(at center: CGFloat) {
        if isSplit { split = center }
    }

    private func remember() {
        if small != nil { staysClosed = !isSplit }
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

    func toggleSplit(at center: CGFloat) {
        begin()
        isSplit.toggle()
        remember()
        Task { withAnimation(.settle) { split = isSplit ? center : 0 } }
    }

    func pick(_ tab: Tab) {
        if tab == .calendar, page == tab.rawValue { returns += 1 }
        go(to: tab)
    }

    func go(to tab: Tab) {
        guard !isSplit else { return }
        if tab == .calendar { (adding, naming) = (false, false) }
        Task { withAnimation(.settle) { page = tab.rawValue } }
    }
}

struct PaneLayout: Layout {
    nonisolated static let gap: CGFloat = 16
    private static let shortest: CGFloat = 160

    var page: CGFloat
    var split: CGFloat
    let space: PaneSpace

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(page, split) }
        set { (page, split) = (newValue.first, newValue.second) }
    }

    private var opened: CGFloat { Panes.opened(split) }
    private var half: CGFloat { Self.gap / 2 * opened }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let raised = space.beside ? 0 : split * space.travel
        let bar = bounds.height - space.bar - raised
        for (view, frame) in zip(subviews, frames(in: bounds.size, bar: bar, raised: raised)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
        let left = space.halfFolded && space.beside ? bounds.width / 2 : space.insets.leading
        let right = bounds.width - space.insets.trailing
        subviews[2].place(at: CGPoint(x: bounds.minX + (left + right) / 2, y: bounds.minY + bar), anchor: .center, proposal: ProposedViewSize(width: right - left, height: nil))
        guard subviews.count > 3 else { return }
        let rest = (SideSeam.touch / 2 - TabBar.grabber / 2) * (1 - opened)
        subviews[3].place(at: CGPoint(x: bounds.minX + bounds.width * (1 - split) - rest, y: bounds.midY), anchor: .center,
                          proposal: ProposedViewSize(width: SideSeam.touch, height: bounds.height))
    }

    private func frames(in size: CGSize, bar: CGFloat, raised: CGFloat) -> [CGRect] {
        guard split > 0 else {
            return [CGRect(origin: CGPoint(x: -page * size.width, y: 0), size: size),
                    CGRect(origin: CGPoint(x: (1 - page) * size.width, y: 0), size: size)]
        }
        let (first, second) = space.beside ? columns(in: size) : rows(in: size, bar: bar, raised: raised)
        return page < 0.5 ? [first, second] : [second, first]
    }

    private func rows(in size: CGSize, bar: CGFloat, raised: CGFloat) -> (CGRect, CGRect) {
        let hidden = (size.height + half - bar - raised) * (1 - opened)
        let seam = bar + hidden
        let above = max(seam - half, Self.shortest), below = max(size.height - seam - half, Self.shortest)
        return (CGRect(x: 0, y: seam - half - above, width: size.width, height: above),
                CGRect(x: 0, y: seam + half, width: size.width, height: below))
    }

    private func columns(in size: CGSize) -> (CGRect, CGRect) {
        let seam = size.width * (1 - split)
        let left = max(seam - half, PaneSpace.narrowest + space.insets.leading), right = max(size.width - seam - half, PaneSpace.narrowest + space.insets.trailing)
        return (CGRect(x: seam - half - left, y: 0, width: left, height: size.height),
                CGRect(x: seam + half, y: 0, width: right, height: size.height))
    }
}

struct PaneClip: ViewModifier, Animatable {
    private static let corner: CGFloat = 28

    var split: CGFloat
    let sheet: Bool
    let beside: Bool

    nonisolated var animatableData: CGFloat {
        get { split }
        set { split = newValue }
    }

    func body(content: Content) -> some View {
        let corner = Self.corner * Panes.opened(split)
        content.compositingGroup().clipShape(UnevenRoundedRectangle(topLeadingRadius: sheet ? corner : 0,
                                                                    bottomLeadingRadius: sheet == beside ? corner : 0,
                                                                    bottomTrailingRadius: sheet ? 0 : corner,
                                                                    topTrailingRadius: sheet == beside ? 0 : corner, style: .continuous))
    }
}
