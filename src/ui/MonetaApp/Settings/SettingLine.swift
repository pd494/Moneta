import SwiftUI

struct SettingGroup<Rows: View>: View {
    private let title: String?
    private let rows: Rows

    init(_ title: String? = nil, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title { SectionTitle(title).padding(.horizontal, 6).padding(.bottom, 4) }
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
        HStack(spacing: 8) {
            SettingWords(title: title, note: note).layoutPriority(1)
            Spacer(minLength: 8)
            control
        }
        .settingRow()
        .hotReload()
    }
}

struct SettingWords: View {
    let title: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.text(15, weight: 500)).foregroundStyle(Color.cardInk)
            if let note { Text(note).font(.text(13, weight: 400)).foregroundStyle(Color.muted) }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .hotReload()
    }
}

struct SettingSwitch: View {
    let title: String
    var note: String?
    @Binding var on: Bool

    var body: some View {
        Toggle(isOn: $on) { SettingWords(title: title, note: note) }
            .settingSwitch()
            .settingRow()
            .sensoryFeedback(.selection, trigger: on)
            .hotReload()
    }
}

struct SettingMenu<Option: Hashable>: View {
    let title: String
    let options: [Option]
    @Binding var picked: Option
    let name: (Option) -> String

    var body: some View {
        PopupMenu(groups: { [options.map { option in PopupChoice(title: name(option), on: option == picked) { picked = option } }] }) {
            SettingLine(title: title) {
                Text(name(picked)).font(.row).foregroundStyle(Color.muted).lineLimit(1).contentTransition(.numericText())
                Image(systemName: "chevron.up.chevron.down").font(.symbol(10, weight: .bold)).foregroundStyle(Color.soft)
            }
            .contentShape(.rect)
        }
        .accessibilityLabel(title)
        .accessibilityValue(name(picked))
        .animation(.snappy(duration: 0.22), value: picked)
        .sensoryFeedback(.selection, trigger: picked)
        .hotReload()
    }
}

struct SettingLinkLine: View {
    let title: String
    var value: String?
    var dot: Color?
    var urgent = false

    var body: some View {
        SettingLine(title: title) {
            if let dot { Circle().fill(dot).frame(width: 9, height: 9) }
            if let value { Text(value).font(.row).foregroundStyle(urgent ? Color.nowLine : Color.muted).lineLimit(1).truncationMode(.middle).fixedSize(horizontal: urgent, vertical: false) }
            Image(systemName: "chevron.right").font(.symbol(12, weight: .bold)).foregroundStyle(Color.soft)
        }
        .contentShape(.rect)
        .hotReload()
    }
}

struct SettingLink: View {
    let title: String
    var value: String?
    var dot: Color?
    var urgent = false
    let open: () -> Void

    var body: some View {
        Button(action: open) { SettingLinkLine(title: title, value: value, dot: dot, urgent: urgent) }.buttonStyle(RowPress()).hotReload()
    }
}

struct SettingAction: View {
    let title: String
    var busy = false
    let run: () -> Void

    var body: some View {
        Button(action: run) { SettingLine(title: title) {}.contentShape(.rect) }.buttonStyle(RowPress()).disabled(busy).hotReload()
    }
}

extension View {
    func settingSwitch() -> some View { tint(.violet).padding(.trailing, 2) }

    func settingRow() -> some View { padding(.horizontal, 6).padding(.vertical, 8).frame(minHeight: 50) }
}
