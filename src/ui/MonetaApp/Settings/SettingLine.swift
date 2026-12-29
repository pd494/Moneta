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
            content.frame(maxWidth: .infinity, alignment: .leading).settingSurface()
            if let footer { Caption(footer).padding(.horizontal, 8) }
        }
        .hotReload()
    }
}

struct SettingHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.text(13, weight: 600))
            .foregroundStyle(Color.muted)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 16)
            .accessibilityAddTraits(.isHeader)
            .hotReload()
    }
}

struct SettingButton<Leading: View>: View {
    enum Weight { case strong, soft, quiet }

    let title: String
    var weight = Weight.soft
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack(spacing: 8) {
            leading.accessibilityHidden(true)
            Text(title).font(.text(16, weight: 600)).multilineTextAlignment(.center)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(fill, in: .capsule)
        .contentShape(.capsule)
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .hotReload()
    }

    private var ink: Color {
        switch weight {
        case .strong: .white
        case .soft: .violetInk
        case .quiet: .cardInk
        }
    }

    private var fill: Color {
        switch weight {
        case .strong: .violet
        case .soft: .violetWash
        case .quiet: .chipFill
        }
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
        SettingCard(title, footer: footer) { VStack(alignment: .leading, spacing: 0) { choices }.padding(.horizontal, 2) }.hotReload()
    }
}

struct SettingGroup<Rows: View>: View {
    private let title: String?
    private let inset: CGFloat
    private let rows: Rows

    init(_ title: String? = nil, inset: CGFloat = 8, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.inset = inset
        self.rows = rows()
    }

    var body: some View {
        SettingCard(title) {
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: rows) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Hairline().padding(.leading, inset).padding(.trailing, 8) }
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
            Text(title.breakingEmails).font(.rowValue).foregroundStyle(Color.cardInk).accessibilityLabel(title)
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
            .padding(.trailing, menu ? -1.5 : -1)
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
                HStack(spacing: 6) {
                    Text(name(picked)).font(.text(14, weight: 600)).foregroundStyle(Color.cardInk).lineLimit(textSize.isLarge ? 2 : 1).multilineTextAlignment(.trailing).fixedSize(horizontal: !textSize.isLarge, vertical: false)
                    SettingArrow(menu: true)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(Color.chipFill, in: .capsule)
                .padding(.leading, 12)
                .frame(minHeight: 50)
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
                Image(systemName: "checkmark").font(.symbol(14, weight: .bold)).foregroundStyle(Color.violetInk).opacity(on ? 1 : 0).padding(.trailing, -1.5)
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
    var value: String?
    var dot: Color?
    var urgent = false

    var body: some View {
        SettingLine(title: title) {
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

extension String {
    var breakingEmails: String { contains("@") ? replacing(/[@.]/) { "\($0.output)\u{200B}" } : self }
}

extension View {
    func settingSwitch() -> some View { tint(.violet).padding(.trailing, 2) }

    func settingRow() -> some View { padding(8).frame(minHeight: 50) }

    func settingSurface() -> some View {
        padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Color.card)
            .clipShape(.rect(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 4)
    }
}
