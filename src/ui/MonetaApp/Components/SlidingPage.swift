import SwiftUI

struct SlidingPage<Top: View, Content: View>: View {
    static var header: CGFloat { 70 }

    let title: String
    let footer: CGFloat
    @Binding var moreBelow: Bool
    @Binding var height: CGFloat
    let back: () -> Void
    @ViewBuilder let top: Top
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: back) {
                HStack(spacing: 14) {
                    Image(systemName: "chevron.left").font(.symbol(16, weight: .bold)).foregroundStyle(Color.muted).frame(width: 22)
                    Text(title)
                        .font(.text(21, weight: 600))
                        .foregroundStyle(Color.cardInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Back")
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 8)
            top
            ScrollView {
                content
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { tall in withAnimation(.snappy(duration: 0.3)) { height = tall } }
                    .padding(.leading, 48)
                    .padding(.trailing, 18)
                    .padding(.bottom, footer)
            }
            .tracksMoreBelow($moreBelow)
            .overlay(alignment: .bottom) { BottomFade(visible: moreBelow) }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.never)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.card)
        .hotReload()
    }
}

extension SlidingPage where Top == EmptyView {
    init(title: String, footer: CGFloat, moreBelow: Binding<Bool>, height: Binding<CGFloat>, back: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(title: title, footer: footer, moreBelow: moreBelow, height: height, back: back, top: { EmptyView() }, content: content)
    }
}
