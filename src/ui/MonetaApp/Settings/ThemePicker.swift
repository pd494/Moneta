import SwiftUI

struct ThemePicker: View {
    @Binding var picked: Appearance

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Theme").padding(.horizontal, 16)
            HStack(spacing: 12) { ForEach(Appearance.allCases, id: \.self, content: tile) }
        }
        .sensoryFeedback(.selection, trigger: picked)
        .hotReload()
    }

    private func tile(_ theme: Appearance) -> some View {
        let on = theme == picked
        return Button { picked = theme } label: {
            VStack(spacing: 10) {
                preview(theme)
                    .padding(3)
                    .overlay { RoundedRectangle(cornerRadius: 21, style: .continuous).strokeBorder(Color.violetInk, lineWidth: 2.5).opacity(on ? 1 : 0) }
                Text(theme.name).font(.text(14, weight: 600)).foregroundStyle(on ? Color.violetInk : Color.muted)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(.easeOut(duration: 0.15), value: on)
    }

    private func preview(_ theme: Appearance) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return ZStack {
            if theme != .dark { sketch(.light) }
            if theme == .dark { sketch(.dark) }
            if theme == .system { sketch(.dark).clipShape(LowerCorner()) }
        }
        .frame(height: 88)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.cardInk.opacity(0.08), lineWidth: 1) }
    }

    private func sketch(_ scheme: ColorScheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            block(Color.rowOff, width: 34, height: 8)
            block(Color.violet, width: 56, height: 16)
            block(Tone.yellow.faint, width: 44, height: 16)
        }
        .padding(.leading, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.card)
        .environment(\.colorScheme, scheme)
    }

    private func block(_ color: Color, width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(color).frame(width: width, height: height)
    }
}

private struct LowerCorner: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
