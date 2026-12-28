import Moneta
import SwiftUI

struct SettingCover<Rows: View>: View {
    private static var corner: CGFloat { 34 }
    private static var overscroll: CGFloat { 600 }

    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(spacing: 0) {
            greeting
            VStack(alignment: .leading, spacing: 0) { rows }
                .padding(.top, 14)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    UnevenRoundedRectangle(topLeadingRadius: Self.corner, topTrailingRadius: Self.corner, style: .continuous)
                        .fill(Color.card)
                        .shadow(color: .black.opacity(0.1), radius: 18, y: -4)
                        .padding(.bottom, -Self.overscroll)
                }
        }
        .background(alignment: .top) { Color.paleViolet.padding(.top, -Self.overscroll) }
        .padding(.horizontal, -16)
        .padding(.top, -8)
        .padding(.bottom, -32)
        .hotReload()
    }

    private var greeting: some View {
        let name = accountStore.calendarAccounts.first.map { contactBook.name(of: $0.guest) } ?? ""
        let first = name.contains("@") ? "" : name.split(separator: " ").first.map(String.init) ?? ""
        return VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(first.isEmpty ? partOfDay : "\(partOfDay),")
                    if !first.isEmpty { Text(first) }
                }
                .font(.text(30, weight: 800))
                .foregroundStyle(Color.cardInk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                ProfileFace(size: 64).padding(4).background(Color.card, in: .circle)
            }
            WeekBlocks()
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 28)
    }

    private var partOfDay: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }
}
