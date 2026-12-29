import SwiftUI

struct Slab: ViewModifier {
    private static let height: CGFloat = 3

    var radius: CGFloat = 22
    @State private var pressed = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let sink: CGFloat = pressed ? 2 : 0
        content
            .clipShape(shape)
            .background(LinearGradient(colors: [.slabTop, .slabFoot], startPoint: .top, endPoint: .bottom), in: shape)
            .overlay {
                shape
                    .strokeBorder(LinearGradient(colors: [.slabShine, .slabEdge], startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
            }
            .offset(y: sink)
            .background {
                shape.fill(Color.slabSide)
                    .offset(y: Self.height)
                    .shadow(color: .slabShadow, radius: pressed ? 6 : 12, y: pressed ? 4 : 10)
            }
            .padding(.bottom, Self.height)
            .animation(pressed ? .press : .pop, value: pressed)
            .onPreferenceChange(SlabPressed.self) { [$pressed] in $pressed.wrappedValue = $0 }
    }
}

struct SlabPressed: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}
