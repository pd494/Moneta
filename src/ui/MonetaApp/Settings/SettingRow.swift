import SwiftUI

struct SettingRow<Leading: View>: View {
    let title: String
    var detail: String?
    var urgent = false
    var value: String?
    var dot: Color?
    var invite: String?
    let open: () -> Void
    @ViewBuilder let leading: Leading

    var body: some View {
        Button(action: open) {
            ViewThatFits(in: .horizontal) {
                row(detail: detail, value: value)
                row(detail: detail ?? value, value: nil)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 6)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .hotReload()
    }

    private func row(detail: String?, value: String?) -> some View {
        HStack(spacing: 12) {
            leading.frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.row).foregroundStyle(Color.cardInk)
                if let detail {
                    HStack(spacing: 6) {
                        if value == nil { mark }
                        Text(detail).font(.text(13, weight: 400)).foregroundStyle(urgent ? Color.nowLine : Color.muted)
                    }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if let value {
                    mark
                    Text(value).font(.row).foregroundStyle(Color.muted)
                }
                if let invite {
                    Text(invite).pill(.violetInk, fill: .violet.opacity(0.1))
                } else {
                    Image(systemName: "chevron.right").font(.symbol(12, weight: .bold)).foregroundStyle(Color.soft)
                }
            }
        }
        .padding(.vertical, detail == nil ? 0 : 7)
        .frame(minHeight: detail == nil ? 48 : 56)
    }

    @ViewBuilder private var mark: some View {
        if let dot { Circle().fill(dot).frame(width: 10, height: 10) }
    }
}

extension SettingRow where Leading == SettingSymbol {
    init(_ title: String, symbol: String, value: String, dot: Color? = nil, open: @escaping () -> Void) {
        self.init(title: title, value: value, dot: dot, open: open) { SettingSymbol(name: symbol) }
    }
}

struct SettingSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name).font(.symbol(16, weight: .bold)).foregroundStyle(Color.soft).contentTransition(.symbolEffect(.replace)).hotReload()
    }
}

struct ActionRow: View {
    let symbol: String
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SettingSymbol(name: symbol).frame(width: 36)
                Text(title).font(.row).foregroundStyle(Color.cardInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .disabled(busy)
        .hotReload()
    }
}
