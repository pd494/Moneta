import SwiftUI

struct SideSeam: View {
    static let touch: CGFloat = 44
    private static let grip: CGFloat = 120

    let panes: Panes
    let space: PaneSpace
    let newEvent: () -> Void

    var body: some View {
        Color.clear
            .contentShape(.rect)
            .allowsHitTesting(panes.isSplit)
            .overlay { handle }
            .overlay(alignment: .bottom) {
                if Seam.current != .sheet, panes.opened > 0 {
                    NewEventButton(size: CGSize(width: Self.touch, height: 56), action: newEvent)
                        .padding(.bottom, max(space.insets.bottom, 8))
                        .opacity(max(0, 2 * panes.opened - 1))
                        .allowsHitTesting(panes.isSplit)
                }
            }
            .modifier(SplitPull(panes: panes, space: space, axis: .horizontal))
            .hotReload()
    }

    private var handle: some View {
        SplitHandle(panes: panes, space: space)
            .frame(width: 5, height: 36)
            .frame(width: Self.touch, height: Self.grip)
            .contentShape(.rect)
            .offset(x: Seam.current == .sheet ? 10 * panes.opened : 0)
    }
}

struct SplitHandle: View {
    let panes: Panes
    let space: PaneSpace

    var body: some View {
        Capsule()
            .fill(Color.cardInk.opacity(0.25).mix(with: .white, by: Seam.current == .sheet ? 0 : max(0, 5 * panes.opened - 4)))
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(panes.isSplit ? "Close the split" : "Show both")
            .accessibilityAction { panes.toggleSplit(at: space.center) }
    }
}

struct NewEventButton: View {
    let size: CGSize
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size.width, height: size.height)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("New event")
    }
}
