import SwiftUI
import UIKit

struct SplitPull: ViewModifier {
    private static let flick: CGFloat = 0.14
    private static let notches: CGFloat = 12

    let panes: Panes
    let space: PaneSpace
    let axis: Axis
    var under: Panes.Tab?
    var grab: EdgeInsets?
    @State private var start: CGFloat?
    @State private var notch = 0
    @State private var closing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .gesture(Pan(axis: axis, begins: begins, changed: pull))
            .overlay { if let grab, panes.isSplit, fits { PullArea(axis: axis, changed: pull).padding(grab) } }
            .sensoryFeedback(.selection, trigger: notch)
            .sensoryFeedback(.impact(weight: .medium), trigger: closing) { _, _ in start != nil }
    }

    private var fits: Bool { (axis == .horizontal) == space.beside }

    private func begins() -> Bool {
        guard fits else { return false }
        guard let under else { return grab == nil || !panes.isSplit }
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
            var split = start - moved / space.travel
            if start == 0, !space.beside { split += TabBar.rise / space.travel * Panes.opened(split) }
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

private struct PullArea: UIViewRepresentable {
    let axis: Axis
    let changed: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void

    func makeCoordinator() -> PanDelegate { PanDelegate(axis: axis, begins: { true }) }

    func makeUIView(context: Context) -> PullView {
        let view = PullView(axis: axis, changed: changed)
        view.pan.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: PullView, context: Context) { view.changed = changed }
}

private final class PullView: UIView {
    let pan = UIPanGestureRecognizer()
    var changed: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void
    private let axis: Axis

    init(axis: Axis, changed: @escaping (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void) {
        self.axis = axis
        self.changed = changed
        super.init(frame: .zero)
        pan.maximumNumberOfTouches = 1
        pan.addTarget(self, action: #selector(panned))
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func panned() {
        let moved = pan.translation(in: nil), speed = pan.velocity(in: nil)
        if axis == .horizontal { changed(pan.state, moved.x, speed.x) } else { changed(pan.state, moved.y, speed.y) }
    }
}
