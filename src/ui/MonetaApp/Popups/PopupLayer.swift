import SwiftUI

struct PopupLayer: View {
    private static let side: CGFloat = 8
    private static let rise: CGFloat = 320
    private static let gap: CGFloat = 6

    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch popups.shown {
            case .question(let question): asked(question)
            case .menu(let groups, let anchor): menu(groups, from: anchor)
            case nil: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .accessibilityAction(.escape) { popups.dismiss() }
        .preferredColorScheme(appearance.scheme)
        .hotReload()
    }

    @ViewBuilder private func asked(_ question: PopupQuestion) -> some View {
        let low = Popups.design.pick == 0
        backdrop(Color.scrim)
        QuestionCard(question: question, low: low)
            .padding(.horizontal, low ? Self.side : 36)
            .padding(.bottom, popups.keyboard > 0 ? popups.keyboard + Self.side : low ? 6 : 0)
            .frame(maxHeight: .infinity, alignment: low ? .bottom : .center)
            .transition(motion(low ? .offset(y: Self.rise) : .scale(scale: 0.95)))
    }

    @ViewBuilder private func menu(_ groups: [[PopupChoice]], from anchor: CGRect) -> some View {
        let screen = UIScreen.main.bounds.size
        let trailing = anchor.midX > screen.width / 2
        let room = popups.room
        let above = anchor.midY > room.lowerBound + (room.upperBound - room.lowerBound) * 0.55
        let corner = CGPoint(x: trailing ? anchor.maxX : anchor.minX, y: above ? anchor.minY - Self.gap : anchor.maxY + Self.gap)
        backdrop(Color.clear)
        MenuCard(groups: groups)
            .padding(trailing ? .trailing : .leading, max(Self.side, trailing ? screen.width - corner.x : corner.x))
            .alignmentGuide(.top) { card in
                let top = above ? corner.y - card.height : corner.y
                return -max(room.lowerBound, min(top, room.upperBound - Self.side - card.height))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: trailing ? .topTrailing : .topLeading)
            .transition(motion(.scale(scale: 0.9, anchor: UnitPoint(x: corner.x / screen.width, y: corner.y / screen.height))))
    }

    private func motion(_ move: AnyTransition) -> AnyTransition {
        reduceMotion ? .opacity : move.combined(with: .opacity)
    }

    private func backdrop(_ color: Color) -> some View {
        color
            .contentShape(.rect)
            .onTapGesture { popups.dismiss() }
            .accessibilityHidden(true)
            .transition(.opacity)
    }
}
