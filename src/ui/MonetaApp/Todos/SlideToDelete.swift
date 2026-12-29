import SwiftUI

struct SlideToDelete: ViewModifier {
    private static let opened: CGFloat = 92
    private static let flick: CGFloat = 0.15

    static func claims(_ point: CGPoint, in row: CGRect) -> Bool { point.x > row.maxX - row.width / 3 }

    let id: String
    let verb: String
    let delete: () -> Void
    @State private var offset: CGFloat = 0
    @State private var start: CGFloat = 0
    @State private var width: CGFloat = 1
    @State private var removed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var open: Bool { todoStore.slidOpen == id }
    private var full: Bool { -offset > width / 2 }

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!open)
            .offset(x: offset)
            .background(alignment: .trailing) { if offset < 0 { trash } }
            .contentShape(.rect)
            .onTapGesture { if open { close() } }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = max($0, 1) }
            .gesture(Pan(axis: .horizontal, toward: open ? nil : .minus, begins: { todoStore.carried == nil && todoStore.sliding == nil && phoneReminders.held == nil }, starts: { point, _ in open || Self.claims(point, in: todoStore.layout.viewport) }, changed: slide))
            .onChange(of: open) { if !open, !removed { withAnimation(motion) { offset = 0 } } }
            .onChange(of: todoStore.undoable) { if todoStore.undoable == nil, removed { restore() } }
            .onAppear(perform: restore)
            .onDisappear { if open { todoStore.slidOpen = nil } }
            .sensoryFeedback(.impact(weight: .medium), trigger: full) { _, _ in todoStore.slidOpen == id }
    }

    private var trash: some View {
        Button(action: remove) {
            HStack(spacing: 6) {
                Image(systemName: "trash").font(.symbol(14, weight: .bold))
                Text(verb).font(.text(14, weight: 600)).fixedSize()
            }
            .foregroundStyle(Color.nowLine)
            .frame(width: Self.opened)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: full ? .leading : .trailing)
            .animation(reduceMotion ? nil : .change, value: full)
            .frame(width: -offset, alignment: .trailing)
            .background(Color.nowLine.opacity(full ? 0.22 : 0.1))
            .clipped()
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityHidden(true)
    }

    private var motion: Animation? { reduceMotion ? nil : .change }

    private func slide(_ state: UIGestureRecognizer.State, moved: CGFloat, speed: CGFloat) {
        switch state {
        case .began:
            start = offset
            todoStore.slidOpen = id
        case .changed:
            offset = min(start + moved, 0)
        case .ended:
            let landing = offset + speed * Self.flick
            if full, landing < -width / 2 { return remove() }
            if landing < -Self.opened / 2 {
                withAnimation(motion) { offset = -Self.opened }
            } else {
                close()
            }
        default:
            close()
        }
    }

    private func remove() {
        guard !removed else { return }
        removed = true
        withAnimation(motion) { offset = -width }
        delete()
        todoStore.slidOpen = nil
    }

    private func restore() {
        removed = false
        withAnimation(motion) { offset = 0 }
    }

    private func close() {
        withAnimation(motion) { offset = 0 }
        todoStore.slidOpen = nil
    }
}
