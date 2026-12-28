import Moneta
import SwiftUI

struct ProfileCard: View {
    let account: Account

    var body: some View {
        let name = contactBook.name(of: account.guest)
        VStack(alignment: .leading, spacing: 16) {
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
            .accessibilityElement(children: .combine)
        }
        .padding(18)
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
    private static let firstHour = 8
    private static let hoursPerRow = 2

    var body: some View {
        HStack(spacing: Self.gap) {
            ForEach(days(of: page(containing: .now, step: 7), step: 7), id: \.self) { day in
                column(blocks(on: day)).opacity(Calendar.current.isDateInToday(day) ? 1 : 0.45)
            }
        }
        .accessibilityHidden(true)
        .hotReload()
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
                        Circle().fill(Color.rowOff).frame(width: 3, height: 3)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: CGFloat(block.rows) * Self.row)
            }
        }
    }

    private func blocks(on day: Date) -> [Block] {
        var blocks: [Block] = [], next = 0
        for event in eventStore.events(on: day).inDayOrder where !event.inAllDayRow && !event.declined {
            let hour = max(0, Int(event.start.timeIntervalSince(day) / 3600) - Self.firstHour)
            let start = max(next, hour / Self.hoursPerRow)
            guard start < Self.rows else { break }
            let length = min(Self.rows - start, max(1, Int((event.end.timeIntervalSince(event.start) / 3600 / Double(Self.hoursPerRow)).rounded())))
            blocks += (next..<start).map { Block(id: $0, rows: 1, tone: nil) }
            blocks.append(Block(id: start, rows: length, tone: event.tone))
            next = start + length
        }
        return blocks + (next..<Self.rows).map { Block(id: $0, rows: 1, tone: nil) }
    }
}
