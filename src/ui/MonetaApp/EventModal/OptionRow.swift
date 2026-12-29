import SwiftUI

struct Line<Content: View>: View {
    let symbol: String
    var tint = Color.soft
    var tap: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.symbol(16, weight: .bold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22, height: max(24, UIFont.text(15, weight: 600).lineHeight))
                .contentShape(.rect)
                .gesture(TapGesture().onEnded { tap?() }, including: tap == nil ? .none : .all)
            content
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .hotReload()
    }
}

struct RowText: View {
    let text: String
    let on: Bool

    init(_ text: String, on: Bool = true) {
        self.text = text
        self.on = on
    }

    var body: some View {
        Text(text)
            .font(on ? .rowValue : .row)
            .foregroundStyle(on ? Color.cardInk : Color.muted)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            .contentShape(.rect)
            .hotReload()
    }
}

struct AddRow: View {
    let symbol: String
    let prompt: String
    let add: () -> Void

    var body: some View {
        Button(action: add) {
            Line(symbol: symbol) { RowText(prompt, on: false) }.contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .hotReload()
    }
}

struct Chevron: View {
    let open: Bool
    let accent: Color

    var body: some View {
        Image(systemName: "chevron.down")
            .font(.symbol(12, weight: .bold))
            .foregroundStyle(open ? accent : Color.soft)
            .rotationEffect(.degrees(open ? 180 : 0))
            .frame(width: 24, height: 24, alignment: .trailing)
            .hotReload()
    }
}

extension View {
    func pill(_ ink: Color, fill: Color? = nil) -> some View {
        font(.text(14, weight: 600))
            .lineLimit(1)
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .frame(minWidth: 34, minHeight: 34)
            .fixedSize()
            .background(fill ?? ink.opacity(0.12), in: .capsule)
            .contentShape(.capsule)
    }
}

struct RowPress: ButtonStyle {
    var corner: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.chipFill.opacity(configuration.isPressed ? 1 : 0), in: .rect(cornerRadius: corner, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(configuration.isPressed ? .press : .pop, value: configuration.isPressed)
    }
}

struct Hairline: View {
    var inset: CGFloat = 0
    var color = Color.hairline

    var body: some View {
        Rectangle().fill(color).frame(height: 1).padding(.leading, inset)
    }
}

struct OptionRow<Leading: View>: View {
    let title: String
    var detail: String?
    var ink = Color.cardInk
    @ViewBuilder let leading: Leading
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                leading.frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.row).foregroundStyle(ink)
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.text(13, weight: 400)).foregroundStyle(Color.muted)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 48)
            .overlay(alignment: .bottom) { Hairline(inset: 42).padding(.trailing, 6) }
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .hotReload()
    }
}

struct Choice: View {
    let title: String
    var note: String?
    var detail: String?
    var dot: Color?
    var last = false
    let on: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let dot { Circle().fill(dot).frame(width: 10, height: 10) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.text(15, weight: on ? 600 : 400))
                        .foregroundStyle(Color.cardInk)
                        .truncationMode(.middle)
                    if let note {
                        Text(note).font(.text(13, weight: 400, digits: true)).foregroundStyle(Color.muted)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail).font(.text(14, weight: 400, digits: true)).foregroundStyle(Color.muted).lineLimit(1)
                }
                Image(systemName: "checkmark")
                    .font(.symbol(13, weight: .bold))
                    .foregroundStyle(accent)
                    .opacity(on ? 1 : 0)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: note == nil ? 44 : 54)
            .overlay(alignment: .bottom) { if !last { Hairline(inset: dot == nil ? 6 : 26).padding(.trailing, 6) } }
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .accessibilityAddTraits(on ? .isSelected : [])
        .hotReload()
    }
}
