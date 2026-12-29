import Moneta
import SwiftUI

struct SettingCard<Content: View>: View {
    private let title: String?
    private let footer: String?
    private let content: Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { SettingHeading(title: title) }
            content.padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).settingCard()
            if let footer { Caption(footer) }
        }
        .hotReload()
    }
}

struct SettingHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.text(14, weight: 600))
            .foregroundStyle(Color.muted)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 16)
            .accessibilityAddTraits(.isHeader)
            .hotReload()
    }
}

struct SettingAdd: View {
    var symbol = "plus"
    let title: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.symbol(15, weight: .semibold))
                .foregroundStyle(Color.violetInk)
                .frame(width: SettingIcon.size, height: SettingIcon.size)
                .accessibilityHidden(true)
            SettingWords(title: title).frame(maxWidth: .infinity, alignment: .leading)
        }
        .settingRow()
        .contentShape(.rect)
        .hotReload()
    }
}

struct SettingChoiceCard<Choices: View>: View {
    private let title: String?
    private let footer: String?
    private let choices: Choices

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder choices: () -> Choices) {
        self.title = title
        self.footer = footer
        self.choices = choices()
    }

    var body: some View {
        SettingCard(title, footer: footer) { VStack(alignment: .leading, spacing: 0) { choices }.padding(.horizontal, 10) }.hotReload()
    }
}

struct SettingGroup<Rows: View>: View {
    private let title: String?
    private let inset: CGFloat
    private let rows: Rows

    init(_ title: String? = nil, inset: CGFloat = 16, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.inset = inset
        self.rows = rows()
    }

    var body: some View {
        SettingCard(title) {
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: rows) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Hairline(inset: inset) }
                        row
                    }
                }
            }
        }
        .hotReload()
    }
}

struct SettingLine<Control: View>: View {
    let title: String
    var note: String?
    var icon: SettingIcon?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 8) {
            if let icon { SettingIconView(icon: icon).padding(.trailing, 6) }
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
            Text(title.breakingEmails).font(.text(16, weight: 600)).foregroundStyle(Color.cardInk).accessibilityLabel(title)
            if let note { Text(note.breakingEmails).font(.text(13, weight: 400)).foregroundStyle(Color.muted).accessibilityLabel(note) }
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

struct SettingArrow: View {
    var menu = false

    var body: some View {
        Image(systemName: menu ? "chevron.up.chevron.down" : "chevron.right")
            .font(.symbol(menu ? 10 : 12, weight: .bold))
            .foregroundStyle(Color.soft)
            .frame(minWidth: 12, alignment: .trailing)
            .accessibilityHidden(true)
            .hotReload()
    }
}

struct SettingMenu<Option: Hashable>: View {
    let title: String
    let options: [Option]
    @Binding var picked: Option
    let name: (Option) -> String

    var body: some View {
        SettingLine(title: title) {
            PopupMenu(groups: { [options.map { option in PopupChoice(title: name(option), on: option == picked) { picked = option } }] }) {
                HStack(spacing: 8) {
                    Text(name(picked)).font(.row).foregroundStyle(Color.muted).lineLimit(textSize.isLarge ? 2 : 1).multilineTextAlignment(.trailing)
                    SettingArrow(menu: true)
                }
                .padding(.leading, 24)
                .frame(minHeight: 54)
                .contentShape(.rect)
            }
            .padding(.vertical, -8)
            .accessibilityLabel(title)
            .accessibilityValue(name(picked))
        }
        .sensoryFeedback(.selection, trigger: picked)
        .hotReload()
    }
}

struct SettingPick: View {
    let title: String
    var dot: Color?
    let on: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 14) {
                if let dot { Circle().fill(dot).frame(width: 12, height: 12).frame(width: SettingIcon.size) }
                SettingWords(title: title).lineLimit(textSize.isLarge ? 3 : 2).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark").font(.symbol(14, weight: .bold)).foregroundStyle(Color.violetInk).opacity(on ? 1 : 0)
            }
            .settingRow()
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(.fade, value: on)
        .hotReload()
    }
}

struct SettingLinkLine: View {
    let title: String
    var icon: SettingIcon?
    var value: String?
    var dot: Color?
    var urgent = false

    var body: some View {
        SettingLine(title: title, icon: icon) {
            if let dot { Circle().fill(dot).frame(width: 9, height: 9) }
            if let value { Text(value).font(.row).foregroundStyle(urgent ? Color.nowLine : Color.muted).lineLimit(1).truncationMode(.middle).fixedSize(horizontal: urgent, vertical: false) }
            SettingArrow()
        }
        .contentShape(.rect)
        .hotReload()
    }
}

struct SettingLink: View {
    let title: String
    var icon: SettingIcon?
    var value: String?
    var dot: Color?
    var urgent = false
    let open: () -> Void

    var body: some View {
        Button(action: open) { SettingLinkLine(title: title, icon: icon, value: value, dot: dot, urgent: urgent) }.buttonStyle(RowPress()).hotReload()
    }
}

struct SettingAction: View {
    let title: String
    var icon: SettingIcon?
    var busy = false
    let run: () -> Void

    var body: some View {
        Button(action: run) { SettingLine(title: title, icon: icon) {}.contentShape(.rect) }.buttonStyle(RowPress()).disabled(busy).hotReload()
    }
}

extension String {
    var breakingEmails: String { contains("@") ? replacing(/[@.]/) { "\($0.output)\u{200B}" } : self }
}

extension View {
    func settingSwitch() -> some View { tint(.violet).padding(.trailing, 2) }

    func settingRow() -> some View { padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 54) }

    func settingCard() -> some View { modifier(Slab()) }
}
