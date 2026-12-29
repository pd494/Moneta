import SwiftUI

struct PopupLayer: View {
    private static let side: CGFloat = 8
    private static let rise: CGFloat = 320

    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let question = popups.shown { asked(question) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .accessibilityAction(.escape) { popups.dismiss() }
        .preferredColorScheme(appearance.scheme)
        .hotReload()
    }

    @ViewBuilder private func asked(_ question: PopupQuestion) -> some View {
        Color.scrim
            .contentShape(.rect)
            .onTapGesture { popups.dismiss() }
            .accessibilityHidden(true)
            .transition(.opacity)
        QuestionCard(question: question)
            .padding(.horizontal, Self.side)
            .padding(.bottom, popups.keyboard > 0 ? popups.keyboard + Self.side : 6)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .transition(reduceMotion ? .opacity : .offset(y: Self.rise).combined(with: .opacity))
    }
}
