import SwiftUI

struct ThemePicker: View {
    @Binding var picked: Appearance

    var body: some View {
        SettingCard("Theme") {
            HStack(spacing: 12) {
                ForEach(Appearance.allCases, id: \.self) { theme in
                    Button { withAnimation(.change) { picked = theme } } label: { ThemeTile(theme: theme, on: theme == picked) }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel(theme.name)
                        .accessibilityAddTraits(theme == picked ? .isSelected : [])
                }
            }
            .padding(8)
        }
        .sensoryFeedback(.selection, trigger: picked)
        .hotReload()
    }
}

private struct ThemeTile: View {
    let theme: Appearance
    let on: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                if theme != .dark { MiniDay().environment(\.colorScheme, .light) }
                if theme != .light { MiniDay().environment(\.colorScheme, .dark) }
            }
            .frame(height: 92)
            .clipShape(shape)
            .overlay { shape.strokeBorder(on ? Color.violet : theme == .dark ? .clear : Color.hairline, lineWidth: on ? 2.5 : 1) }
            Text(theme.name)
                .font(.text(13, weight: 600))
                .foregroundStyle(on ? Color.violetInk : Color.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .hotReload()
    }
}

private struct MiniDay: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            block(.blue, height: 18)
            block(.green, height: 28)
            block(.yellow, height: 14)
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.canvas)
        .hotReload()
    }

    private func block(_ tone: Tone, height: CGFloat) -> some View {
        HStack(spacing: 3) {
            Capsule().fill(tone.faint).frame(width: 2.5)
            Spacer(minLength: 0)
        }
        .padding(3)
        .frame(height: height)
        .background(tone.block, in: .rect(cornerRadius: 5, style: .continuous))
    }
}
