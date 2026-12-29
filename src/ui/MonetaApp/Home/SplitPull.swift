import SwiftUI

struct SplitPull: ViewModifier {
    private static let flick: CGFloat = 0.14
    private static let notches: CGFloat = 12

    let panes: Panes
    let space: PaneSpace
    let axis: Axis
    var under: Panes.Tab?
    @State private var start: CGFloat?
    @State private var notch = 0
    @State private var closing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .gesture(Pan(axis: axis, begins: begins, changed: pull))
            .sensoryFeedback(.selection, trigger: notch)
            .sensoryFeedback(.impact(weight: .medium), trigger: closing) { _, _ in start != nil }
    }

    private func begins() -> Bool {
        guard (axis == .horizontal) == space.beside else { return false }
        guard let under else { return true }
        return panes.isSplit && panes.tab != under && !panes.sorting && todoStore.carried == nil
    }

    private func pull(_ state: UIGestureRecognizer.State, moved: CGFloat, speed: CGFloat) {
        let highest = space.limits.upperBound
        switch state {
        case .began:
            panes.begin()
            panes.pulling = true
            start = panes.split
            closing = panes.split < Panes.lowest
        case .changed:
            guard let start else { return }
            let split = start - moved / space.travel
            withTransaction(\.tracksVelocity, true) { panes.split = split > highest ? highest + (split - highest) * 0.25 : max(split, 0) }
            notch = Int(panes.split * Self.notches)
            closing = panes.split < Panes.lowest
        default:
            guard start != nil else { return }
            start = nil
            panes.pulling = false
            withAnimation(reduceMotion ? .fade : .settle) {
                panes.release(toward: panes.split - speed / space.travel * Self.flick, within: space.limits)
            }
        }
    }
}
