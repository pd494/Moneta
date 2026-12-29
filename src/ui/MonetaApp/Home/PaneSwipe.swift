import SwiftUI

struct PaneSwipe: ViewModifier {
    private static let flick: CGFloat = 0.2

    let panes: Panes
    let from: Panes.Tab
    @Binding var mode: CalendarMode
    let begins: () -> Bool
    @State private var previousMode: CalendarMode?
    @State private var swipes = 0
    @State private var width: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = max($0, 1) }
            .gesture(Pan(axis: .horizontal, toward: from == .todos ? .plus : nil, begins: { !panes.isSplit && panes.page == from.rawValue && todoStore.carried == nil && begins() }, changed: swipe))
    }

    private func swipe(_ state: UIGestureRecognizer.State, moved: CGFloat, speed: CGFloat) {
        switch state {
        case .began:
            panes.begin()
            swipes += 1
            previousMode = previousMode ?? mode
            mode = .month
        case .changed:
            withTransaction(\.tracksVelocity, true) { panes.page = min(max(from.rawValue - moved / width, 0), 1) }
        case .ended:
            land(on: panes.page - speed / width * Self.flick < 0.5 ? .calendar : .todos)
        default:
            land(on: from)
        }
    }

    private func land(on tab: Panes.Tab) {
        let landed = swipes
        if tab == .calendar { previousMode = nil }
        withAnimation(reduceMotion ? .fade : .settle) { panes.page = tab.rawValue } completion: {
            guard landed == swipes, let previousMode else { return }
            mode = previousMode
            self.previousMode = nil
        }
    }
}
