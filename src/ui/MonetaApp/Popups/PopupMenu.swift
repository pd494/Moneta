import SwiftUI

struct PopupMenu<Label: View>: View {
    let groups: () -> [[PopupChoice]]
    @ViewBuilder let label: Label

    var body: some View {
        Menu { GlassChoices(groups: groups()) } label: { label }
            .menuStyle(.button)
            .menuOrder(.fixed)
            .buttonStyle(PressStyle())
            .hotReload()
    }
}

private struct GlassChoices: View {
    let groups: [[PopupChoice]]

    private var checked: Bool { groups.joined().contains(where: \.on) }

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
                if let symbol = choice.symbol, !checked { SwiftUI.Label(choice.title, systemImage: symbol) } else { Text(choice.title) }
            }
        }
    }
}
