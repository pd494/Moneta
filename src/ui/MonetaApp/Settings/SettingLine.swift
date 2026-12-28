import SwiftUI

struct SettingGroup<Rows: View>: View {
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: rows) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Hairline().padding(.horizontal, 6) }
                    row
                }
            }
        }
        .hotReload()
    }
}

struct SettingLine<Control: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 16) {
            SettingWords(title: title, note: note)
            control
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 6)
        .frame(minHeight: 58)
        .hotReload()
    }
}

struct SettingWords: View {
    let title: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.rowValue).foregroundStyle(Color.cardInk)
            if let note { Text(note).font(.text(13, weight: 400)).foregroundStyle(Color.muted) }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hotReload()
    }
}

struct SettingSwitch: View {
    let title: String
    var note: String?
    @Binding var on: Bool

    var body: some View {
        Toggle(isOn: $on) { SettingWords(title: title, note: note) }
            .tint(.violet)
            .padding(.vertical, 13)
            .padding(.horizontal, 6)
            .frame(minHeight: 58)
            .sensoryFeedback(.selection, trigger: on)
            .hotReload()
    }
}

struct SettingMenu<Option: Hashable>: View {
    let title: String
    var note: String?
    let options: [Option]
    @Binding var picked: Option
    let name: (Option) -> String

    var body: some View {
        SettingLine(title: title, note: note) {
            PopupMenu(groups: { [options.map { option in PopupChoice(title: name(option), on: option == picked) { picked = option } }] }) {
                HStack(spacing: 5) {
                    Text(name(picked)).contentTransition(.numericText())
                    Image(systemName: "chevron.up.chevron.down").font(.symbol(10, weight: .bold))
                }
                .font(.text(14, weight: 600))
                .foregroundStyle(Color.violetInk)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(Color.violet.opacity(0.1), in: .capsule)
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .fixedSize()
            .accessibilityLabel(title)
            .accessibilityValue(name(picked))
            .animation(.snappy(duration: 0.22), value: picked)
        }
        .sensoryFeedback(.selection, trigger: picked)
        .hotReload()
    }
}

struct SettingLink: View {
    let title: String
    var note: String?
    var value: String?
    var dot: Color?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            SettingLine(title: title, note: note) {
                HStack(spacing: 8) {
                    if let dot { Circle().fill(dot).frame(width: 10, height: 10) }
                    if let value { Text(value).font(.row).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle) }
                    Image(systemName: "chevron.right").font(.symbol(12, weight: .bold)).foregroundStyle(Color.soft)
                }
                .frame(maxWidth: value == nil ? nil : 150, alignment: .trailing)
            }
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .hotReload()
    }
}
