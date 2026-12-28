import SwiftUI

struct SlidingPage<Top: View, Content: View>: View {
    static var header: CGFloat { 70 }

    var centered = false
    let title: String
    let footer: CGFloat
    @Binding var moreBelow: Bool
    @Binding var height: CGFloat
    let back: () -> Void
    @ViewBuilder let top: Top
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if centered {
                    name(size: 17)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, 44)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(alignment: .leading) { backButton { chevron.frame(width: 44, height: 44, alignment: .leading) } }
                } else {
                    backButton {
                        HStack(spacing: 14) {
                            chevron
                            name(size: 21)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 8)
            top
            ScrollView {
                content
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { tall in withAnimation(.snappy(duration: 0.3)) { height = tall } }
                    .padding(.leading, centered ? 18 : 48)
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

    private var chevron: some View {
        Image(systemName: "chevron.left").font(.symbol(16, weight: .bold)).foregroundStyle(Color.muted).frame(width: 22)
    }

    private func name(size: CGFloat) -> some View {
        Text(title)
            .font(.text(size, weight: 600))
            .foregroundStyle(Color.cardInk)
            .lineLimit(1)
            .truncationMode(.middle)
            .minimumScaleFactor(0.7)
    }

    private func backButton(@ViewBuilder label: () -> some View) -> some View {
        Button(action: back, label: { label().contentShape(.rect) })
            .buttonStyle(PressStyle())
            .accessibilityLabel("Back")
    }
}

extension SlidingPage where Top == EmptyView {
    init(centered: Bool = false, title: String, footer: CGFloat, moreBelow: Binding<Bool>, height: Binding<CGFloat>, back: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(centered: centered, title: title, footer: footer, moreBelow: moreBelow, height: height, back: back, top: { EmptyView() }, content: content)
    }
}
