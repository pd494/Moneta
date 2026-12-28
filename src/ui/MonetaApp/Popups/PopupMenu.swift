import SwiftUI

struct PopupMenu<Label: View>: View {
    let groups: () -> [[PopupChoice]]
    @ViewBuilder let label: Label
    @State private var frame = CGRect.zero

    var body: some View {
        Group {
            if Popups.menus.pick == 0 {
                Menu { GlassChoices(groups: groups()) } label: { label }
                    .menuStyle(.button)
                    .menuOrder(.fixed)
            } else {
                Button { popups.open(groups(), from: frame) } label: { label }
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame = $0 }
            }
        }
        .buttonStyle(PressStyle())
        .hotReload()
    }
}

private struct GlassChoices: View {
    let groups: [[PopupChoice]]

    var body: some View {
        ForEach(Array(groups.enumerated()), id: \.offset) { _, choices in
            Section {
                ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                    row(choice, picks: choices.contains(where: \.on))
                }
            }
        }
    }

    @ViewBuilder private func row(_ choice: PopupChoice, picks: Bool) -> some View {
        if picks {
            Toggle(choice.title, isOn: Binding { choice.on } set: { _ in choice.run() })
        } else {
            Button(role: choice.destructive ? .destructive : nil, action: choice.run) {
                if let symbol = choice.symbol { SwiftUI.Label(choice.title, systemImage: symbol) } else { Text(choice.title) }
            }
        }
    }
}

struct MenuCard: View {
    private static let inset: CGFloat = 6
    private static let corner: CGFloat = 14

    let groups: [[PopupChoice]]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { place, choices in
                if place > 0 { Hairline().padding(.vertical, Self.inset).padding(.horizontal, -Self.inset) }
                ForEach(choices) { row($0) }
            }
        }
        .padding(Self.inset)
        .frame(minWidth: 168)
        .fixedSize()
        .background {
            RoundedRectangle(cornerRadius: Self.corner + Self.inset, style: .continuous)
                .fill(Color.raised)
                .stroke(Color.cardInk.opacity(0.06), lineWidth: 0.5)
                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
                .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        }
        .accessibilityElement(children: .contain)
        .hotReload()
    }

    private func row(_ choice: PopupChoice) -> some View {
        Button { popups.close(then: choice.run) } label: {
            HStack(spacing: 24) {
                Text(choice.title).font(.text(15, weight: choice.on ? 600 : 400))
                Spacer(minLength: 0)
                if let symbol = choice.symbol { Image(systemName: symbol).font(.symbol(14, weight: .regular)).frame(width: 20) }
            }
            .foregroundStyle(choice.destructive ? Color.nowLine : .cardInk)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(MenuPress(on: choice.on))
        .accessibilityAddTraits(choice.on ? .isSelected : [])
    }

    private struct MenuPress: ButtonStyle {
        let on: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(Color.chipFill.opacity(on || configuration.isPressed ? 1 : 0), in: .rect(cornerRadius: MenuCard.corner, style: .continuous))
                .animation(.press, value: configuration.isPressed)
        }
    }
}
