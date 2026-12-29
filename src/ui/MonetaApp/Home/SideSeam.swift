import SwiftUI

struct SideSeam: View {
    static let touch: CGFloat = 44
    private static let grab = EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
    private static let grip: CGFloat = 120

    let panes: Panes
    let space: PaneSpace
    let newEvent: () -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .overlay { handle }
            .modifier(SplitPull(panes: panes, space: space, axis: .horizontal, grab: Self.grab))
            .hotReload()
    }

    private var handle: some View {
        SplitHandle(panes: panes, space: space, newEvent: newEvent)
            .frame(width: 5, height: 36)
            .frame(width: Self.touch, height: Self.grip)
            .contentShape(.rect)
    }
}

struct SplitHandle: View {
    let panes: Panes
    let space: PaneSpace
    let newEvent: () -> Void

    var body: some View {
        Capsule()
            .fill(Color.cardInk.opacity(0.25).mix(with: .white, by: max(0, 5 * panes.opened - 4)))
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(panes.isSplit ? "Close the split" : "Show both")
            .accessibilityAction { panes.toggleSplit(at: space.center) }
            .accessibilityActions { if panes.isSplit { Button("New event", action: newEvent) } }
    }
}
