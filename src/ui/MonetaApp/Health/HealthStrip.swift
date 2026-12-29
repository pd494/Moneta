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
                    HealthBadge(entry: entry, size: side - 4, onSky: true).frame(width: side, height: side)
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
                if case .sleep(let sleep) = piece.entry { night(of: sleep, in: piece) }
            }
            .clipShape(shape)
            .frame(width: side, height: piece.height)
            .background { if ringed { shape.stroke(Color.canvas, lineWidth: 2 * Self.ring) } }
    }

    private func night(of sleep: Sleep, in piece: Piece) -> some View {
        let stages = sleep.spans.map { span in
            let top: CGFloat = GridPage.hours(span.start, in: day) * scaled
            let bottom: CGFloat = GridPage.hours(span.end, in: day) * scaled
            return Stars.Run(top: top - piece.top, bottom: bottom - piece.top, gap: span.stage.starGap)
        }
        return ZStack {
            Color.night
            Stars(runs: sleep.hasStages ? stages : [Stars.Run(top: 0, bottom: piece.height, gap: 22)])
        }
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

struct HealthBadge: View {
    let entry: HealthEntry
    let size: CGFloat
    var onSky = false

    var body: some View {
        let asleep = entry.kind == .sleep
        Image(systemName: entry.symbol)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .foregroundStyle(asleep ? .white : entry.tone.onFaint)
            .frame(width: size * 0.62, height: size * 0.62)
            .frame(width: size, height: size)
            .background {
                if !asleep { Circle().fill(entry.tone.faint) } else if !onSky { Circle().fill(Color.night) }
            }
            .hotReload()
    }
}

private extension Color {
    static let night = LinearGradient(colors: [Color(0x4B3A9E), Color(0x6A4FBE), Color(0x8C6FD8)], startPoint: .top, endPoint: .bottom)
}

private struct Stars: View {
    struct Run {
        let top, bottom: CGFloat
        let gap: CGFloat?
    }

    private static let spots: [(x: CGFloat, radius: CGFloat)] = [(0.3, 1), (0.72, 0.6), (0.5, 0.8), (0.22, 0.7), (0.66, 1.1), (0.4, 0.6), (0.78, 0.8)]
    private static let arm: CGFloat = 2.4
    private static let empty: CGFloat = 6

    let runs: [Run]

    var body: some View {
        Canvas { context, size in
            let light = Color(0xE4EAFF)
            var y = Self.empty
            var count = 0
            while y < size.height {
                guard let gap = runs.first(where: { $0.top <= y && y < $0.bottom })?.gap else {
                    y += Self.empty
                    continue
                }
                let spot = Self.spots[count % Self.spots.count]
                let x = spot.x * size.width
                if count % 3 == 1 && size.width > 3 * Self.arm {
                    var cross = Path()
                    cross.move(to: CGPoint(x: x - Self.arm, y: y))
                    cross.addLine(to: CGPoint(x: x + Self.arm, y: y))
                    cross.move(to: CGPoint(x: x, y: y - Self.arm))
                    cross.addLine(to: CGPoint(x: x, y: y + Self.arm))
                    context.stroke(cross, with: .color(light), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
                } else {
                    let dot = CGRect(x: x - spot.radius, y: y - spot.radius, width: 2 * spot.radius, height: 2 * spot.radius)
                    context.fill(Path(ellipseIn: dot), with: .color(light.opacity(0.85)))
                }
                y += gap
                count += 1
            }
        }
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

    var starGap: CGFloat? {
        switch self {
        case .deep: 4.5
        case .core, .asleep: 22
        case .rem: 44
        case .awake, .inBed: nil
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
