import Moneta
import SwiftUI

struct ProfileCard: View {
    let account: Account

    var body: some View {
        let name = contactBook.name(of: account.guest)
        VStack(alignment: .leading, spacing: 0) {
            WeekBlocks()
            HStack(spacing: 14) {
                AccountFace(account: account, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.text(20, weight: 700)).foregroundStyle(Color.cardInk)
                    if name != account.email { Text(account.email).font(.text(14, weight: 400)).foregroundStyle(Color.muted) }
                }
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .padding(18)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingCard(corner: 26)
        .hotReload()
    }
}

struct AccountFace: View {
    let account: Account
    let size: CGFloat

    var body: some View {
        let calendars = eventStore.calendars(of: account)
        Face(guest: account.guest, size: size, tone: Tone(hex: (calendars.first { $0.primary == true } ?? calendars.first)?.backgroundColor))
            .accessibilityHidden(true)
            .hotReload()
    }
}

private struct WeekBlocks: View {
    private static let rows = 6
    private static let row: CGFloat = 14
    private static let gap: CGFloat = 6

    var body: some View {
        let days = days(of: page(containing: .now, step: 7), step: 7), week = days.map(Self.timed)
        if let first = week.joined().map(\.start).min(), let last = week.joined().map(\.end).max() {
            let hoursPerRow = max(1, (last - first) / Double(Self.rows))
            HStack(spacing: Self.gap) {
                ForEach(days.indices, id: \.self) { place in
                    column(Self.blocks(of: week[place], first: first, hoursPerRow: hoursPerRow)).opacity(Calendar.current.isDateInToday(days[place]) ? 1 : 0.5)
                }
            }
            .padding(18)
            .background(LinearGradient(colors: [.paleViolet, .paleViolet.opacity(0.4)], startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
            .hotReload()
        }
    }

    private struct Timed {
        let start: Double
        let end: Double
        let tone: Tone
    }

    private struct Block: Identifiable {
        let id: Int
        let rows: Int
        let tone: Tone?
    }

    private func column(_ blocks: [Block]) -> some View {
        VStack(spacing: 0) {
            ForEach(blocks) { block in
                Group {
                    if let tone = block.tone {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tone.faint).padding(.vertical, 1.5)
                    } else {
                        Circle().fill(Color.violetInk.opacity(0.5)).frame(width: 3, height: 3)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: CGFloat(block.rows) * Self.row)
            }
        }
    }

    private static func timed(on day: Date) -> [Timed] {
        eventStore.events(on: day).inDayOrder
            .filter { !$0.inAllDayRow && !$0.declined && $0.start >= day }
            .map { Timed(start: $0.start.timeIntervalSince(day) / 3600, end: $0.end.timeIntervalSince(day) / 3600, tone: $0.tone) }
    }

    private static func blocks(of events: [Timed], first: Double, hoursPerRow: Double) -> [Block] {
        var blocks: [Block] = [], next = 0
        for event in events {
            let start = max(next, Int((event.start - first) / hoursPerRow))
            guard start < rows else { break }
            let length = min(rows - start, max(1, Int(((event.end - event.start) / hoursPerRow).rounded())))
            blocks += (next..<start).map { Block(id: $0, rows: 1, tone: nil) }
            blocks.append(Block(id: start, rows: length, tone: event.tone))
            next = start + length
        }
        return blocks + (next..<rows).map { Block(id: $0, rows: 1, tone: nil) }
    }
}
