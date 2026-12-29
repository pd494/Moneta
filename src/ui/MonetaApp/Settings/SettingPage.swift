import SwiftUI

struct SettingPage<Content: View>: View {
    private static var edge: CGFloat { 16 }

    let title: String
    var sky = Color.ground
    var floor = Color.ground
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                content
            }
            .frame(maxWidth: .readable, alignment: .leading)
            .padding(.horizontal, Self.edge)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .background { VStack(spacing: 0) { sky; floor }.ignoresSafeArea() }
        .background { SwipeBack() }
        .toolbarBackground(sky, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(title).font(.allo(17, weight: 700)).foregroundStyle(Color.cardInk).lineLimit(1).accessibilityAddTraits(.isHeader)
            }
        }
        .hotReload()
    }
}
