import Moneta
import SwiftUI

struct SleepOnGrid: View {
    enum Look: Int { case wave, shade, event }

    static let design = Design("Sleep", count: 3)
    static var look: Look { Look(rawValue: design.pick)! }

    private static let labeled: CGFloat = 24

    let sleep: Sleep
    let day: Date
    let width: CGFloat
    let scaled: CGFloat
    let covers: [Slot]
    private var entry: HealthEntry { .sleep(sleep) }

    var body: some View {
        let top = GridPage.hours(sleep.start, in: day), bottom = GridPage.hours(sleep.end, in: day)
        let height = max((bottom - top) * scaled - 2 * GridPage.gap, GridPage.shortest)
        let narrow = width < 80
        let foot = clearing(from: bottom * scaled)
        SleepWave(steps: steps(from: top), vertical: true)
            .fill(entry.tone.faint.opacity(0.2))
            .frame(width: max(0, width - 2), height: height)
            .clipShape(.rect(cornerRadius: EventPill.radius(height), style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if foot - top * scaled >= Self.labeled, entry.ends(on: day) {
                    Text(narrow ? HealthEntry.short(entry.length) : "\(entry.title) \(HealthEntry.short(entry.length))")
                        .font(.allo(narrow ? EventPill.narrowPoints : 12, weight: 600))
                        .foregroundStyle(entry.tone.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, narrow ? 3 : 8)
                        .padding(.bottom, (narrow ? 3 : 5) + bottom * scaled - foot)
                }
            }
            .contentShape(.rect)
            .offset(y: top * scaled + GridPage.gap)
            .hotReload()
    }

    private func clearing(from bottom: CGFloat) -> CGFloat {
        covers.reversed().reduce(bottom) { foot, slot in
            let top = slot.top * scaled, end = max(slot.bottom * scaled, top + GridPage.shortest)
            return top < foot && end > foot - Self.labeled ? top : foot
        }
    }

    private func steps(from top: Double) -> [SleepWave.Step] {
        guard Self.look == .wave, sleep.hasStages else { return [] }
        return SleepWave.steps(of: sleep) { (GridPage.hours($0, in: day) - top) * scaled }
    }
}

struct SleepWave: Shape {
    struct Step { var start, end, depth: CGFloat }

    private static let shortest: CGFloat = 5
    private static let softest: CGFloat = 9

    let steps: [Step]
    let vertical: Bool

    static func steps(of sleep: Sleep, at place: (Date) -> CGFloat) -> [Step] {
        var steps: [Step] = []
        for span in sleep.spans.sorted(by: { $0.start < $1.start }) {
            let start = max(place(span.start), steps.last?.end ?? 0), end = place(span.end), depth = depth(of: span.stage)
            guard end > start else { continue }
            if let last = steps.indices.last, end - start < shortest || steps[last].depth == depth {
                steps[last].end = end
            } else {
                if let last = steps.indices.last { steps[last].end = start }
                steps.append(Step(start: start, end: end, depth: depth))
            }
        }
        return steps
    }

    private static func depth(of stage: SleepSample.Stage) -> CGFloat {
        switch stage {
        case .awake: 0.3
        case .rem: 0.55
        case .core, .asleep, .inBed: 0.78
        case .deep: 1
        }
    }

    func path(in rect: CGRect) -> Path {
        guard let first = steps.first, let last = steps.last else { return Path(rect) }
        let across = vertical ? rect.width : rect.height
        func point(_ depth: CGFloat, _ along: CGFloat) -> CGPoint {
            vertical ? CGPoint(x: rect.minX + depth * across, y: rect.minY + along) : CGPoint(x: rect.minX + along, y: rect.minY + depth * across)
        }
        var path = Path()
        path.move(to: point(0, first.start))
        path.addLine(to: point(first.depth, first.start))
        for (step, next) in zip(steps, steps.dropFirst()) {
            let soft = min(Self.softest, (step.end - step.start) / 2, (next.end - next.start) / 2)
            path.addLine(to: point(step.depth, step.end - soft))
            path.addCurve(to: point(next.depth, step.end + soft), control1: point(step.depth, step.end), control2: point(next.depth, step.end))
        }
        path.addLine(to: point(last.depth, last.end))
        path.addLine(to: point(0, last.end))
        path.closeSubpath()
        return path
    }
}
