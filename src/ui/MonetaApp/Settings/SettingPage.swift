import SwiftUI

struct SettingPage<Content: View>: View {
    private static var edge: CGFloat { 10 }
    private static var titleHeight: CGFloat { 34 }

    let title: String
    var headed = true
    @ViewBuilder let content: Content
    @State private var passed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if headed {
                    Text(title).font(.allo(24, weight: 700)).foregroundStyle(Color.cardInk).padding(.horizontal, 6).accessibilityAddTraits(.isHeader)
                }
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.edge)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > Self.titleHeight } action: { _, now in
            withAnimation(.easeOut(duration: 0.15)) { passed = now }
        }
        .background(Color.canvas)
        .background { SwipeBack() }
        .toolbarBackground(Color.canvas, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(title).font(.text(17, weight: 600)).foregroundStyle(Color.cardInk).lineLimit(1).opacity(passed || !headed ? 1 : 0)
            }
        }
        .hotReload()
    }
}
