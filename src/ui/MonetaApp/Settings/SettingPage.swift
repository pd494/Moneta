import Moneta
import SwiftUI

struct SettingPage<Content: View>: View {
    private static var edge: CGFloat { 12 }
    private static var titleEnd: CGFloat { 44 }

    let title: String
    var account: Account?
    @ViewBuilder let content: Content
    @State private var scrolled = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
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
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > Self.titleEnd } action: { _, past in scrolled = past }
        .background(Color.canvas)
        .background { SwipeBack() }
        .toolbarBackground(Color.canvas, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(title).font(.allo(16, weight: 600)).foregroundStyle(Color.cardInk).lineLimit(1).opacity(scrolled ? 1 : 0).animation(.fade, value: scrolled).accessibilityHidden(true)
            }
        }
        .hotReload()
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.text(28, weight: 700)).tracking(-0.4).foregroundStyle(Color.cardInk).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                if let account {
                    Text(account.email.breakingEmails).font(.text(14, weight: 400)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle).accessibilityLabel(account.email)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if account != nil { ProfileFace(size: 52) }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }
}
