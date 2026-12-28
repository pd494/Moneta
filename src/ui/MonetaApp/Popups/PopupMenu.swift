import SwiftUI

struct PopupMenu<Label: View>: View {
    let groups: () -> [[PopupChoice]]
    @ViewBuilder let label: Label
    @State private var frame = CGRect.zero

    var body: some View {
        Button { popups.open(groups(), from: frame) } label: { label }
            .buttonStyle(PressStyle())
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame = $0 }
            .hotReload()
    }
}

struct MenuCard: View {
    let groups: [[PopupChoice]]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { place, choices in
                if place > 0 { Hairline().padding(.vertical, 6).padding(.horizontal, 10) }
                ForEach(choices) { row($0) }
            }
        }
        .padding(8)
        .frame(minWidth: 180)
        .fixedSize()
        .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.raised).shadow(color: .black.opacity(0.16), radius: 20, y: 8) }
        .rim(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .contain)
        .hotReload()
    }

    private func row(_ choice: PopupChoice) -> some View {
        Button { popups.close(then: choice.run) } label: {
            HStack(spacing: 12) {
                if let symbol = choice.symbol {
                    Image(systemName: symbol).font(.symbol(14, weight: .bold)).foregroundStyle(choice.destructive ? Color.nowLine : .soft).frame(width: 22)
                }
                Text(choice.title).font(.text(15, weight: choice.on ? 600 : 400)).foregroundStyle(choice.destructive ? Color.nowLine : .cardInk)
                Spacer(minLength: 20)
                if choice.on { Image(systemName: "checkmark").font(.symbol(13, weight: .bold)).foregroundStyle(Color.violetInk) }
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .accessibilityAddTraits(choice.on ? .isSelected : [])
    }
}
