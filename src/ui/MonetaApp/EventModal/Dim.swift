import SwiftUI

struct Dim: View {
    let shown: Bool
    let hole: Bool
    let tap: () -> Void
    @State private var origin = CGPoint.zero

    var body: some View {
        Color(light: .black.opacity(0.14), dark: .black.opacity(0.5))
            .opacity(shown ? 1 : 0)
            .ignoresSafeArea()
            .onGeometryChange(for: CGPoint.self, of: { $0.frame(in: .global).origin }) { origin = $0 }
            .contentShape(Cutout(hole: hole ? eventStore.sketchFrame.map { $0.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -4, dy: -22) } : nil), eoFill: true)
            .onTapGesture(perform: tap)
            .accessibilityLabel("Close")
            .accessibilityAddTraits(.isButton)
            .hotReload()
    }
}

private struct Cutout: Shape {
    let hole: CGRect?

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -200, dy: -200))
        if let hole { path.addRect(hole) }
        return path
    }
}
