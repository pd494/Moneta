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
                HealthBadge(entry: entry, size: 22).accessibilityHidden(true)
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
            case .sleep(let sleep): SleepDetails(sleep: sleep, tone: entry.tone)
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
                Text(subtitle).font(.text(13, weight: 600)).foregroundStyle(Color.soft)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var subtitle: String {
        let day = EventForm.day(entry.end)
        guard entry.kind == .workouts else { return day }
        return "\(day) \u{00B7} \(Todo.length(HealthEntry.minutes(entry.length)))"
    }
}

private struct WorkoutFigures: View {
    let workout: Workout
    let distance: String?

    var body: some View {
        let energy = workout.calories.flatMap { $0 < 1 ? nil : Measurement(value: $0, unit: UnitEnergy.kilocalories).formatted(.measurement(width: .abbreviated, usage: .workout, numberFormatStyle: .number.precision(.fractionLength(0)))) }
        let heartRate = workout.heartRate.map { "\(Int($0.rounded())) bpm" }
        let figures = [("Distance", "point.topleft.down.to.point.bottomright.curvepath", distance), ("Energy", "flame", energy), ("Heart rate", "waveform.path.ecg", heartRate)]
        ForEach(figures, id: \.0) { name, symbol, value in
            if let value {
                Line(symbol: symbol) {
                    HStack(spacing: 12) {
                        RowText(name, on: false)
                        Text(value).font(.text(15, weight: 600, digits: true)).foregroundStyle(Color.cardInk).fixedSize()
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct SleepDetails: View {
    private static let rows: [SleepSample.Stage] = [.awake, .rem, .core, .deep]
    private static let row: CGFloat = 22
    private static let bar: CGFloat = 10
    private static let names: CGFloat = 40
    private static let times: CGFloat = 50

    let sleep: Sleep
    let tone: Tone
    @State private var touched: Date?
    @State private var reached: CGFloat = 0

    private var length: TimeInterval { sleep.end.timeIntervalSince(sleep.start) }
    private var under: SleepSample.Stage? { touched.flatMap { time in sleep.spans.last { $0.start <= time && time < $0.end }?.stage.charted } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FigureRow(figures: totals, size: 22)
                .opacity(touched == nil ? 1 : 0)
                .overlay(alignment: .leading) {
                    if let touched {
                        Text([under?.name, EventForm.clock(touched)].compactMap(\.self).joined(separator: ", "))
                            .font(.text(19, weight: 600, digits: true))
                            .foregroundStyle(Color.cardInk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.leading, 42)
                            .accessibilityHidden(true)
                    }
                }
            if sleep.hasStages { chart }
        }
        .sensoryFeedback(.selection, trigger: under) { _, stage in stage != nil }
        .hotReload()
    }

    private var chart: some View {
        let rows = Self.rows.filter { time(in: $0) >= 60 }
        let height = CGFloat(rows.count) * Self.row
        return HStack(alignment: .top, spacing: 2) {
            column(rows.map(\.name), width: Self.names, alignment: .leading)
                .font(.text(13, weight: 400))
                .foregroundStyle(Color.muted)
            VStack(spacing: 4) {
                plot(rows)
                    .frame(height: height)
                hours
            }
            column(rows.map { total($0) }, width: Self.times, alignment: .trailing)
                .font(.text(13, weight: 600, digits: true))
                .foregroundStyle(Color.cardInk)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sleep stages: \(rows.map { "\($0.name) \(total($0))" }.joined(separator: ", ")). \(spoken)")
    }

    private func column(_ texts: [String], width: CGFloat, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            ForEach(texts.indices, id: \.self) { index in
                Text(texts[index]).frame(height: Self.row)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(width: width, alignment: Alignment(horizontal: alignment, vertical: .center))
    }

    private func plot(_ rows: [SleepSample.Stage]) -> some View {
        GeometryReader { space in
            let width = space.size.width
            ZStack(alignment: .topLeading) {
                ForEach(Array(sleep.spans.enumerated()), id: \.offset) { _, span in
                    if let row = rows.firstIndex(of: span.stage.charted) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(span.stage.charted == .awake ? Color.soft.opacity(0.5) : tone.faint)
                            .frame(width: max(2, x(span.end, in: width) - x(span.start, in: width) - 1), height: Self.bar)
                            .offset(x: x(span.start, in: width), y: CGFloat(row) * Self.row + (Self.row - Self.bar) / 2)
                    }
                }
                if let touched {
                    Rectangle()
                        .fill(Color.soft)
                        .frame(width: 1)
                        .offset(x: x(touched, in: width))
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
            }
            .frame(width: width, height: space.size.height, alignment: .topLeading)
            .contentShape(.rect)
            .gesture(LongPress(duration: 0.1) { state, point in follow(state, point.x / width) })
            .gesture(Pan(axis: .horizontal, located: { reached = $0.x / width }) { state, _, _ in follow(state, reached) })
        }
    }

    private var marks: [Date] {
        let calendar = Calendar.current
        let step = max(1, Int((length / 3600 / 4).rounded(.up)))
        var marks: [Date] = []
        var mark = calendar.dateInterval(of: .hour, for: sleep.start)!.end
        while mark < sleep.end {
            if calendar.component(.hour, from: mark).isMultiple(of: step) { marks.append(mark) }
            mark += 3600
        }
        return marks
    }

    private var hours: some View {
        GeometryReader { space in
            ForEach(marks, id: \.self) { mark in
                Text(Locale.autoupdatingCurrent.clock(Calendar.current.component(.hour, from: mark), short: true))
                    .fixedSize()
                    .position(x: x(mark, in: space.size.width), y: space.size.height / 2)
            }
        }
        .frame(height: 16)
        .font(.text(11, weight: 400, digits: true))
        .foregroundStyle(Color.muted)
    }

    private func follow(_ state: UIGestureRecognizer.State, _ place: CGFloat) {
        switch state {
        case .began, .changed: touched = sleep.start + min(max(Double(place) * length, 0), length - 1)
        default: withAnimation(.fade) { touched = nil }
        }
    }

    private var spoken: String {
        sleep.spans.sorted { $0.start < $1.start }.map { "\($0.stage.charted.name) at \(EventForm.clock($0.start))" }.joined(separator: ", ")
    }

    private func x(_ date: Date, in width: CGFloat) -> CGFloat { width * date.timeIntervalSince(sleep.start) / length }

    private var totals: [Figure] {
        if sleep.onlyInBed { return [Figure(name: "In bed", value: HealthEntry.short(length))] }
        let inBed = sleep.inBed.map { Figure(name: "In bed", value: HealthEntry.short($0)) }
        return [Figure(name: "Asleep", value: HealthEntry.short(sleep.asleep)), inBed].compactMap(\.self)
    }

    private func time(in stage: SleepSample.Stage) -> TimeInterval {
        sleep.time(in: stage) + (stage == .core ? sleep.time(in: .asleep) : 0)
    }

    private func total(_ stage: SleepSample.Stage) -> String { HealthEntry.short(time(in: stage)) }
}

private struct Figure {
    let name, value: String
}

private struct FigureRow: View {
    let figures: [Figure]
    var size: CGFloat = 15

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(figures, id: \.name) { figure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(figure.value).font(.text(size, weight: 600, digits: true)).foregroundStyle(Color.cardInk)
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
