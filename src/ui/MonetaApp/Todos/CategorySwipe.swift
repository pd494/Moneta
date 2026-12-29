import SwiftUI

struct CategorySwipe<Page: View>: ViewModifier {
    private static var flick: CGFloat { 0.2 }

    let panes: Panes
    let page: (Category) -> Page
    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 1
    @State private var next: Category?
    @State private var step = 1
    @State private var landing = false
    @State private var swipes = 0
    @State private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .overlay { if let next { page(next).offset(x: offset + CGFloat(step) * width) } }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = max($0, 1) }
            .contentShape(.rect)
            .gesture(Pan(axis: .horizontal, toward: toward, begins: begins, starts: starts, changed: swipe))
            .onChange(of: todoStore.category.id) { if !dragging { reset() } }
    }

    private var toward: FloatingPointSign? {
        if todoStore.neighbor(-1) == nil { return .minus }
        return todoStore.neighbor(1) == nil ? .plus : nil
    }

    private func begins() -> Bool {
        (panes.isSplit || panes.page == Panes.Tab.todos.rawValue)
            && todoStore.carried == nil && todoStore.sliding == nil && todoStore.slidOpen == nil && phoneReminders.held == nil
    }

    private func starts(_ point: CGPoint, _ along: CGFloat) -> Bool {
        along > 0 || !SlideToDelete.claims(point, in: todoStore.layout.viewport) || !(todoStore.category.id == Category.reminders.id ? phoneReminders.row(at: point) != nil : todoStore.todo(rowAt: point) != nil)
    }

    private func swipe(_ state: UIGestureRecognizer.State, moved: CGFloat, speed: CGFloat) {
        switch state {
        case .began:
            finish()
            swipes += 1
            dragging = true
        case .changed:
            step = moved < 0 ? 1 : -1
            next = todoStore.neighbor(step)
            withTransaction(\.tracksVelocity, true) { offset = next == nil ? 0 : min(max(moved, -width), width) }
        case .ended:
            dragging = false
            let aim = offset + speed * Self.flick
            land(turning: abs(aim) > width / 2 && aim * offset > 0)
        default:
            dragging = false
            land(turning: false)
        }
    }

    private func land(turning: Bool) {
        let landed = swipes
        landing = turning && next != nil
        withAnimation(reduceMotion ? .fade : .settle) { offset = landing ? -CGFloat(step) * width : 0 } completion: {
            if landed == swipes { finish() }
        }
    }

    private func finish() {
        let turned = landing ? next : nil
        reset()
        if let turned { todoStore.selected = turned.id }
    }

    private func reset() {
        (offset, next, landing) = (0, nil, false)
    }
}
