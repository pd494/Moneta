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
        return Group {
            if case .sleep(let sleep) = piece.entry {
                Constellation(stars: stars(of: sleep, in: piece))
            } else {
                shape.fill(piece.entry.tone.fill)
                    .background { if ringed { shape.stroke(Color.canvas, lineWidth: 2 * Self.ring) } }
            }
        }
        .frame(width: side, height: piece.height)
    }

    private func stars(of sleep: Sleep, in piece: Piece) -> [Constellation.Star] {
        let inset = Constellation.inset
        let end = piece.height - side
        let stages = sleep.spans.sorted { $0.start < $1.start }.map { span in
            let middle: CGFloat = (GridPage.hours(span.start, in: day) + GridPage.hours(span.end, in: day)) / 2 * scaled
            return Constellation.Star(depth: span.stage.depth, y: middle - piece.top, bright: span.stage == .deep)
        }
        let loose: [(CGFloat, CGFloat)] = [(0.5, 0), (0.2, 0.35), (0.7, 0.7)]
        let path: [Constellation.Star] = sleep.hasStages ? stages : loose.map { Constellation.Star(depth: $0.0, y: end * $0.1, bright: false) }
        var shown: [Constellation.Star] = []
        for star in path where star.y >= inset && star.y <= end - inset && star.y - (shown.last?.y ?? -.infinity) >= Constellation.spacing {
            shown.append(star)
        }
        return [Constellation.Star(depth: 0.5, y: inset, bright: true)] + shown.filter { $0.y >= inset + Constellation.spacing }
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

    var body: some View {
        Image(systemName: entry.symbol)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .foregroundStyle(entry.kind == .sleep ? Color.starlight : entry.tone.onFaint)
            .frame(width: size * 0.62, height: size * 0.62)
            .frame(width: size, height: size)
            .background(entry.kind == .sleep ? Color.clear : entry.tone.faint, in: .circle)
            .hotReload()
    }
}

private struct Constellation: View {
    struct Star {
        let depth: CGFloat
        let y: CGFloat
        let bright: Bool
    }

    static let inset: CGFloat = 4
    static let spacing: CGFloat = 14

    let stars: [Star]

    var body: some View {
        Canvas { context, size in
            let points = stars.map { CGPoint(x: min(2, size.width / 2) + $0.depth * max(0, size.width - 4), y: $0.y) }
            var line = Path()
            line.addLines(points + [CGPoint(x: size.width / 2, y: size.height - size.width)])
            context.stroke(line, with: .color(.starlight.opacity(0.3)), lineWidth: 1)
            for (star, point) in zip(stars, points) {
                if star.bright && size.width >= 12 {
                    context.fill(Self.sparkle(at: point, arm: 4), with: .color(.starlight))
                } else {
                    context.fill(Path(ellipseIn: CGRect(x: point.x - 1.5, y: point.y - 1.5, width: 3, height: 3)), with: .color(.starlight))
                }
            }
        }
    }

    private static func sparkle(at center: CGPoint, arm: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: center.x, y: center.y - arm))
        for tip in [CGPoint(x: arm, y: 0), CGPoint(x: 0, y: arm), CGPoint(x: -arm, y: 0), CGPoint(x: 0, y: -arm)] {
            path.addQuadCurve(to: CGPoint(x: center.x + tip.x, y: center.y + tip.y), control: center)
        }
        return path
    }
}

private extension Color {
    static let starlight = Color(light: 0x7252D6, dark: 0xB7A1F7)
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

    var depth: CGFloat {
        switch self {
        case .deep: 1
        case .core, .asleep: 0.65
        case .rem: 0.35
        case .awake, .inBed: 0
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
