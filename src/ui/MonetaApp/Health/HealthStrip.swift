import Moneta
import SwiftUI

struct HealthStrips: View {
    struct Piece {
        let entry: HealthEntry
        let top, height: CGFloat

        var bottom: CGFloat { top + height }
    }

    private static let labeledColumn: CGFloat = 80
    private static let markedColumn: CGFloat = 60
    private static let roomyColumn: CGFloat = 120
    private static let ring: CGFloat = 1.5
    private static let touch = CGSize(width: 44, height: 30)

    let day: Date
    let width: CGFloat
    let scaled: CGFloat
    let covers: [Slot]

    private var side: CGFloat { Self.side(in: width) }

    private static func side(in column: CGFloat) -> CGFloat { column < markedColumn ? 6 : column < roomyColumn ? 16 : 22 }

    static func lane(in column: CGFloat) -> CGFloat { side(in: column) + 3 }

    static func pieces(on day: Date, width: CGFloat, scaled: CGFloat) -> [Piece] {
        healthStore.entries(on: day)
            .filter { !$0.isNight }
            .sorted { ($0.kind == .sleep ? 0 : 1, $0.start) < ($1.kind == .sleep ? 0 : 1, $1.start) }
            .map { entry in
                let top: CGFloat = GridPage.hours(entry.start, in: day) * scaled
                let bottom: CGFloat = GridPage.hours(entry.end, in: day) * scaled
                return Piece(entry: entry, top: top + GridPage.gap, height: max(bottom - top - 2 * GridPage.gap, side(in: width)))
            }
    }

    var body: some View {
        let pieces = Self.pieces(on: day, width: width, scaled: scaled)
        ZStack(alignment: .topLeading) {
            ForEach(Array(pieces.enumerated()), id: \.element.entry.id) { index, piece in
                strip(piece, ringed: pieces[..<index].contains { $0.top < piece.bottom && piece.top < $0.bottom }, under: Array(pieces[(index + 1)...]))
            }
        }
        .hotReload()
    }

    private func strip(_ piece: Piece, ringed: Bool, under above: [Piece]) -> some View {
        let entry = piece.entry
        let row = entry.row
        let ends = entry.kind == .workouts || entry.ends(on: day)
        let symbolTop = mark(of: piece, atTop: entry.kind == .workouts || !ends, under: above)
        let slack = max(0, Self.touch.height - piece.height) / 2
        return ZStack(alignment: .topLeading) {
            drawing(piece, ringed: ringed)
                .frame(minWidth: min(Self.touch.width, width), minHeight: Self.touch.height, alignment: .leading)
                .contentShape(.rect)
            if let symbolTop, width >= Self.markedColumn {
                HStack(spacing: 4) {
                    HealthBadge(entry: entry, size: side - 4).frame(width: side, height: side)
                    if width >= Self.labeledColumn, ends, !covered(from: symbolTop) { label(entry) }
                }
                .contentShape(.rect)
                .padding(.top, max(0, symbolTop - piece.top) + slack)
            }
        }
        .onTapGesture { eventStore.open(row) }
        .speaks(row)
        .offset(y: piece.top - slack)
    }

    private func drawing(_ piece: Piece, ringed: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: side / 2, style: .circular)
        return shape
            .fill(piece.entry.tone.fill)
            .overlay(alignment: .top) {
                if case .sleep(let sleep) = piece.entry, sleep.hasStages { bands(of: sleep, in: piece) }
            }
            .clipShape(shape)
            .frame(width: side, height: piece.height)
            .background { if ringed { shape.stroke(Color.canvas, lineWidth: 2 * Self.ring) } }
    }

    private func bands(of sleep: Sleep, in piece: Piece) -> some View {
        ZStack(alignment: .top) {
            ForEach(Array(sleep.spans.enumerated()), id: \.offset) { _, span in
                let top: CGFloat = GridPage.hours(span.start, in: day) * scaled
                let bottom: CGFloat = GridPage.hours(span.end, in: day) * scaled
                Rectangle()
                    .fill(piece.entry.tone.faint.opacity(span.stage.band))
                    .frame(height: max(0, bottom - top))
                    .offset(y: top - piece.top)
            }
        }
        .frame(height: piece.height, alignment: .top)
    }

    private func label(_ entry: HealthEntry) -> some View {
        let title = Text(entry.title).font(.allo(12, weight: 600)).foregroundStyle(entry.tone.label)
        let detail = Text(entry.detail).font(.allo(12, weight: 500)).foregroundStyle(Color.muted)
        return Text("\(title) \(detail)").lineLimit(1)
    }

    private func mark(of piece: Piece, atTop: Bool, under above: [Piece]) -> CGFloat? {
        var y = atTop ? piece.top : piece.bottom - side
        for other in atTop ? above : above.reversed() where other.top < y + side && other.bottom > y {
            y = atTop ? other.bottom + Self.ring : other.top - Self.ring - side
        }
        return y >= piece.top - 0.5 && y + side <= piece.bottom + 0.5 ? y : nil
    }

    private func covered(from y: CGFloat) -> Bool {
        covers.contains { slot in
            let top: CGFloat = slot.top * scaled
            return top < y + side && max(slot.bottom * scaled, top + GridPage.shortest) > y
        }
    }
}

struct NightRow: View {
    private static let full: CGFloat = 200
    private static let line: CGFloat = 4
    private static let mark: CGFloat = 12
    private static let touch: CGFloat = 28

    let dates: [Date]
    let leading, trailing, width: CGFloat

    var body: some View {
        let nights = dates.map { healthStore.night(on: $0) }
        if nights.contains(where: { $0 != nil }) {
            let column = max(0, (width - leading - trailing) / CGFloat(dates.count))
            HStack(spacing: 0) {
                Color.clear.frame(width: leading, height: Self.mark)
                ForEach(Array(nights.enumerated()), id: \.offset) { _, night in
                    Group {
                        if let night { row(night, roomy: column >= Self.full) } else { Color.clear.frame(height: 1) }
                    }
                    .frame(width: column)
                }
                Spacer(minLength: 0)
            }
            .overlay(alignment: .bottom) { Hairline(color: .gridLine) }
            .hotReload()
        }
    }

    private func row(_ entry: HealthEntry, roomy: Bool) -> some View {
        HStack(spacing: 8) {
            if roomy { symbol("moon.fill") }
            if case .sleep(let sleep) = entry { NightLine(sleep: sleep).frame(height: Self.line) }
            if roomy {
                symbol("sun.max.fill")
                Text(HealthEntry.short(entry.length))
                    .font(.allo(12, weight: 600))
                    .monospacedDigit()
                    .foregroundStyle(Color.muted)
                    .fixedSize()
            }
        }
        .padding(.horizontal, roomy ? 2 : 4)
        .frame(height: Self.touch)
        .contentShape(.rect)
        .onTapGesture { eventStore.open(entry.row) }
        .speaks(entry.row)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .foregroundStyle(Color.muted)
            .frame(width: Self.mark, height: Self.mark)
            .accessibilityHidden(true)
    }
}

private struct NightLine: View {
    let sleep: Sleep

    var body: some View {
        Canvas { context, size in
            let whole = CGRect(origin: .zero, size: size)
            context.clip(to: Path(roundedRect: whole, cornerRadius: size.height / 2))
            let color = Color(light: 0x7A52DB, dark: 0xB299F5)
            guard sleep.hasStages else { return context.fill(Path(whole), with: .color(color)) }
            let length = sleep.end.timeIntervalSince(sleep.start)
            for span in sleep.spans {
                let x = size.width * span.start.timeIntervalSince(sleep.start) / length
                let width = size.width * span.end.timeIntervalSince(span.start) / length
                context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(color.opacity(span.stage.strength)))
            }
        }
    }
}

private extension HealthEntry {
    var isNight: Bool {
        guard case .sleep(let sleep) = self else { return false }
        return !sleep.isNap(in: .current)
    }
}

private extension HealthStore {
    func night(on day: Date) -> HealthEntry? {
        entries(on: day).filter { $0.isNight && $0.ends(on: day) }.max { $0.length < $1.length }
    }
}

private extension SleepSample.Stage {
    var strength: Double {
        switch self {
        case .deep: 1
        case .core, .asleep: 0.65
        case .rem: 0.4
        case .awake, .inBed: 0.15
        }
    }
}

struct HealthBadge: View {
    let entry: HealthEntry
    let size: CGFloat

    var body: some View {
        Image(systemName: entry.symbol)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .foregroundStyle(entry.tone.onFaint)
            .frame(width: size * 0.62, height: size * 0.62)
            .frame(width: size, height: size)
            .background(entry.tone.faint, in: .circle)
            .hotReload()
    }
}

extension SleepSample.Stage {
    var charted: Self { self == .asleep ? .core : self }

    var name: String {
        switch self {
        case .awake: "Awake"
        case .rem: "REM"
        case .core, .asleep: "Core"
        case .deep: "Deep"
        case .inBed: "In bed"
        }
    }

    var band: Double {
        switch self {
        case .deep: 0.65
        case .core, .asleep: 0.42
        case .rem: 0.24
        case .awake, .inBed: 0
        }
    }
}
