import SwiftUI

struct SettingPage<Content: View>: View {
    private static var edge: CGFloat { 12 }

    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Group(subviews: content) { sections in
                    ForEach(sections) { section in
                        if section.id != sections.first?.id { Hairline().padding(.horizontal, -Self.edge) }
                        section
                    }
                }
            }
            .frame(maxWidth: .readable, alignment: .leading)
            .padding(.horizontal, Self.edge)
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(Color.canvas)
        .background { SwipeBack() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(title).font(.allo(16, weight: 600)).foregroundStyle(Color.cardInk).lineLimit(1).accessibilityAddTraits(.isHeader)
            }
        }
        .hotReload()
    }
}
