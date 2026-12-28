import SwiftUI

extension View {
    func tracksMoreBelow(_ more: Binding<Bool>) -> some View {
        onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height < $0.contentSize.height - 12 } action: { _, below in
            withAnimation(.easeOut(duration: 0.15)) { more.wrappedValue = below }
        }
    }
}

struct BottomFade: View {
    let visible: Bool

    var body: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .overlay { LinearGradient(colors: [Color.card.opacity(0), Color.card.opacity(0.35)], startPoint: .top, endPoint: .bottom) }
            .mask { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom) }
            .frame(height: 52)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(false)
            .hotReload()
    }
}
