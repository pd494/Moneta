import Moneta
import SwiftUI

struct HealthCard: View {
    let entry: HealthEntry
    @State private var closing = false

    var body: some View {
        Card(closing: closing, paged: false, target: nil, pageHeight: 0, leave: { _ in closing = true }) {
            if healthStore.opened?.id == entry.id { healthStore.opened = nil }
        } header: {
            HStack(spacing: 14) {
                Circle().fill(entry.tone.faint).frame(width: 12, height: 12).frame(width: 22)
                Text(entry.title)
                    .font(.text(22, weight: 600))
                    .foregroundStyle(Color.cardInk)
                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            }
        } rows: {
            time
            switch entry {
            case .workout(let workout): WorkoutFigures(workout: workout, distance: entry.distance)
            case .sleep(let sleep): if sleep.hasStages { SleepStages(sleep: sleep, tone: entry.tone) }
            }
            Line(symbol: "heart") {
                Text("\(entry.source) \u{00B7} only on this iPhone").font(.row).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
        } page: { _ in
        }
        .onOpenURL { if WidgetLink($0)?.leavesCard == true { closing = true } }
        .hotReload()
    }

    private var time: some View {
        Line(symbol: "clock") {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(EventForm.clock(entry.start))
                    Image(systemName: "arrow.right").font(.symbol(12, weight: .bold)).foregroundStyle(Color.soft)
                    Text(EventForm.clock(entry.end))
                }
                .font(.text(19, weight: 600, digits: true))
                .foregroundStyle(Color.cardInk)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Text("\(EventForm.day(entry.end)) \u{00B7} \(length)").font(.text(13, weight: 600)).foregroundStyle(Color.soft)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var length: String {
        let length = EventForm.length(entry.end - entry.length, entry.end)
        guard case .sleep(let sleep) = entry, !sleep.onlyInBed else { return length }
        return length + " asleep"
    }
}

private struct WorkoutFigures: View {
    let workout: Workout
    let distance: String?

    var body: some View {
        let energy = workout.calories.flatMap { $0 < 1 ? nil : Measurement(value: $0, unit: UnitEnergy.kilocalories).formatted(.measurement(width: .abbreviated, usage: .workout, numberFormatStyle: .number.precision(.fractionLength(0)))) }
        let heartRate = workout.heartRate.map { "\(Int($0.rounded())) bpm" }
        let figures = [distance.map { Figure(name: "Distance", value: $0) }, energy.map { Figure(name: "Energy", value: $0) }, heartRate.map { Figure(name: "Heart rate", value: $0) }]
        if figures.contains(where: { $0 != nil }) { FigureRow(figures: figures.compactMap(\.self)) }
    }
}

private struct SleepStages: View {
    private static let height: CGFloat = 72

    let sleep: Sleep
    let tone: Tone

    var body: some View {
        let length = sleep.end.timeIntervalSince(sleep.start)
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { space in
                let steps = SleepWave.steps(of: sleep) { space.size.width * $0.timeIntervalSince(sleep.start) / length }
                SleepWave(steps: steps, vertical: false).fill(tone.faint.opacity(0.3))
            }
            .frame(height: Self.height)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .padding(.leading, 42)
            .padding(.trailing, 6)
            .padding(.vertical, 8)
            .accessibilityHidden(true)
            FigureRow(figures: figures)
        }
        .hotReload()
    }

    private var figures: [Figure] {
        let stages: [(String, SleepSample.Stage)] = [("Deep", .deep), ("Core", .core), ("REM", .rem), ("Awake", .awake)]
        return stages.compactMap { name, stage in
            let time = sleep.time(in: stage)
            return time < 60 ? nil : Figure(name: name, value: HealthEntry.short(time))
        }
    }
}

private struct Figure {
    let name, value: String
}

private struct FigureRow: View {
    let figures: [Figure]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(figures, id: \.name) { figure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(figure.value).font(.text(15, weight: 600, digits: true)).foregroundStyle(Color.cardInk)
                    Text(figure.name).font(.text(13, weight: 400)).foregroundStyle(Color.muted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.leading, 42)
        .padding(.trailing, 6)
        .padding(.vertical, 10)
        .hotReload()
    }
}
