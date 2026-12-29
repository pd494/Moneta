import SwiftUI

struct PopupLayer: View {
    private static let side: CGFloat = 8
    private static let rise: CGFloat = 320

    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.roomy) private var roomy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let question = popups.shown { asked(question, in: proxy.size) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .onGeometryChange(for: CGSize.self, of: \.size) { popups.resized(to: $0) }
        .accessibilityAction(.escape) { popups.dismiss() }
        .preferredColorScheme(appearance.scheme)
        .hotReload()
    }

    @ViewBuilder private func asked(_ question: PopupQuestion, in screen: CGSize) -> some View {
        Color.scrim
            .contentShape(.rect)
            .onTapGesture { popups.dismiss() }
            .accessibilityHidden(true)
            .transition(.opacity)
        QuestionCard(question: question)
            .padding(.horizontal, Self.side)
            .modifier(CardPlace())
            .environment(\.paneSpace, PaneSpace(size: screen, insets: popups.edges, roomy: roomy))
            .padding(.leading, popups.edges.leading)
            .padding(.trailing, popups.edges.trailing)
            .padding(.bottom, popups.keyboard > 0 ? popups.keyboard + Self.side : 6)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .transition(reduceMotion ? .opacity : .offset(y: Self.rise).combined(with: .opacity))
    }
}
