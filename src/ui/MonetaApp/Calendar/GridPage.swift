import SwiftUI

struct GridPages: View {
    let pages: ClosedRange<Int>
    let step: Int
    let scaled: CGFloat
    let clearance: CGFloat

    var body: some View {
        LazyHStack(spacing: 0) {
            ForEach(pages, id: \.self) { page in
                GridPage(page: page, step: step, scaled: scaled, clearance: clearance)
                    .padding(.leading, TimeGrid.overhang)
                    .containerRelativeFrame(.horizontal)
            }
        }
        .scrollTargetLayout()
    }
}

struct GridPage: View {
    private static let nowDot: CGFloat = 10
    private static let space = "page"
    static let shortest: CGFloat = 15
    static let gap: CGFloat = 1.5

    let page: Int
    let step: Int
    let scaled: CGFloat
    let clearance: CGFloat
    @State private var listed: Listed?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(columns(of: page, step: step), id: \.self) { day in
                column(day)
            }
        }
        .coordinateSpace(.named(Self.space))
        .popover(item: $listed, attachmentAnchor: .rect(.rect(CGRect(origin: listed?.point ?? .zero, size: CGSize(width: 1, height: 1))))) { list in
            DayEvents(day: list.day) { event in
                listed = nil
                eventStore.open(event)
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    private func column(_ day: Date) -> some View {
        GeometryReader { proxy in
            let all = Self.slots(on: day, width: proxy.size.width, scaled: scaled).filter { $0.event.key != eventStore.lifted?.key }
            HealthStrips(day: day, width: proxy.size.width, scaled: scaled)
            if proxy.size.width < EventPill.widestNarrow {
                NarrowDay(slots: all.filter { !$0.folded }, width: proxy.size.width, scaled: scaled)
            } else {
                ForEach(all.filter { !$0.folded }, id: \.event.key) { slot in
                    let height = max((slot.bottom - slot.top) * scaled - 2 * Self.gap, Self.shortest)
                    EventBlock(event: slot.event, detail: slot.event.duration,
                               size: CGSize(width: max(0, proxy.size.width * slot.width - 2), height: height))
                        .fadesWhenOver(slot.event)
                        .background {
                            let ring: CGFloat = slot.stacked ? 1 : 0
                            RoundedRectangle(cornerRadius: EventPill.radius(height) + ring, style: .continuous).fill(Color.canvas).padding(-ring)
                        }
                        .offset(x: proxy.size.width * slot.left, y: slot.top * scaled + Self.gap)
                        .transition(.identity)
                        .onTapGesture { eventStore.open(slot.event) }
                        .speaks(slot.event)
                }
            }
            ForEach(folds(all), id: \.row) { fold in
                foldLabel(fold, width: proxy.size.width)
                    .onTapGesture(coordinateSpace: .named(Self.space)) { point in
                        if eventStore.opened == nil { listed = Listed(day: day, point: point) }
                    }
            }
        }
        .padding(.leading, TimeGrid.inset(step))
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .leading) {
            if step > 1 {
                VStack(spacing: 0) {
                    Color.gridLine
                    LinearGradient(colors: [.gridLine, .gridLine.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: clearance)
                }
                .frame(width: TimeGrid.line)
            }
        }
        .overlay(alignment: .topLeading) { nowLine(day) }
    }

    private func foldLabel(_ fold: Fold, width: CGFloat) -> some View {
        let height = max((fold.bottom - fold.top) * scaled - 2 * Self.gap, Self.shortest)
        let shape = RoundedRectangle(cornerRadius: EventPill.radius(height), style: .continuous)
        return Text("+\(fold.count)")
            .font(.allo(EventPill.narrowPoints, weight: 700))
            .monospacedDigit()
            .foregroundStyle(Color.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.top, EventPill.narrowTop(height))
            .frame(width: max(0, width * fold.width - 2), height: height, alignment: .top)
            .background(Color.cardInk.opacity(0.06), in: shape)
            .background(Color.canvas, in: shape)
            .contentShape(.rect)
            .offset(x: width * fold.left, y: fold.top * scaled + Self.gap)
            .accessibilityElement()
            .accessibilityLabel("\(fold.count) more event\(fold.count == 1 ? "" : "s")")
            .accessibilityAddTraits(.isButton)
    }

    private func nowLine(_ day: Date) -> some View {
        TimelineView(.everyMinute) { context in
            let y = Self.hours(context.date, in: day) * scaled
            if Calendar.current.isDate(day, inSameDayAs: context.date) {
                Rectangle()
                    .fill(Color.nowLine)
                    .frame(height: 2)
                    .overlay(alignment: .leading) {
                        Circle()
                            .fill(Color.nowLine)
                            .frame(width: Self.nowDot, height: Self.nowDot)
                            .offset(x: -TimeGrid.overhang)
                    }
                    .offset(y: y - 1)
            }
        }
        .allowsHitTesting(false)
    }

    private func folds(_ slots: [Slot]) -> [Fold] {
        Dictionary(grouping: slots.filter(\.folded), by: \.row).values.map { group in
            Fold(row: group[0].row, count: group.count, top: group.map(\.top).min()!, bottom: group.map(\.bottom).max()!,
                 left: group[0].left, width: group[0].width)
        }
    }

    static func hours(_ date: Date, in day: Date) -> Double {
        guard date > day else { return 0 }
        guard Calendar.current.isDate(date, inSameDayAs: day) else { return 24 }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Double(parts.hour!) + Double(parts.minute!) / 60
    }

    static func slots(on day: Date, width: CGFloat, scaled: CGFloat) -> [Slot] {
        guard width > 0 else { return [] }
        let shortest = Double(Self.shortest / scaled)
        let sorted = eventStore.events(on: day)
            .filter { !$0.inAllDayRow }
            .map { event in
                let top = hours(event.start, in: day), bottom = hours(event.end, in: day)
                return Slot(event: event, top: top, bottom: preferences.saved.roomyShortEvents ? min(max(bottom, top + 0.5), 24) : bottom)
            }
            .sorted { ($0.top, $1.bottom, $0.event.title, $0.event.id) < ($1.top, $0.bottom, $1.event.title, $1.event.id) }
        var groups: [[Slot]] = []
        var end = 0.0
        for slot in sorted {
            if groups.isEmpty || slot.top >= end { groups.append([]) }
            groups[groups.count - 1].append(slot)
            end = max(end, slot.bottom, slot.top + shortest)
        }
        let strips = HealthStrips.pieces(on: day, width: width, scaled: scaled)
        var placed: [Slot] = []
        for group in groups {
            let beside = group.contains { slot in
                let top: CGFloat = slot.top * scaled, bottom: CGFloat = max(slot.bottom, slot.top + shortest) * scaled
                return strips.contains { $0.top < bottom && top < $0.bottom }
            }
            let lane = beside ? HealthStrips.lane(in: width) : 0
            let room = max(1, width - lane)
            let first = placed.count
            placed += place(group, width: room, scaled: scaled).map { slot in
                var slot = slot
                slot.row += first
                slot.left = Double(lane / width) + slot.left * Double(room / width)
                slot.width *= Double(room / width)
                return slot
            }
        }
        return placed
    }

    private static func place(_ sorted: [Slot], width: CGFloat, scaled: CGFloat) -> [Slot] {
        let shortest = Double(Self.shortest / scaled)
        let together = Double(EventPill.titleHeight(CGSize(width: width, height: scaled)) / scaled)
        let cascade = Double(EventPill.lead(width) / width)
        let deepest = max(0, 1 - Double(EventPill.narrowest / width))
        let readable = Double(EventPill.readable / width)
        let fold = Double(EventPill.foldWidth / width)
        var placed: [Slot] = []
        var row: Range<Int> = 0..<0
        var columns: [Double] = []
        for var slot in sorted {
            let end = max(slot.bottom, slot.top + shortest)
            let under = placed.indices.filter { placed[$0].top < end && slot.top < max(placed[$0].bottom, placed[$0].top + shortest) }
            let inset = under.map { placed[$0].left + cascade }.max() ?? 0
            if inset > deepest, let fold = under.last(where: { placed[$0].folded }) {
                slot.folded = true
                slot.joined = true
                slot.row = placed[fold].row
                slot.left = placed[fold].left
                slot.width = placed[fold].width
                placed.append(slot)
                continue
            }
            if under.contains(where: { row.contains($0) && slot.top - placed[$0].top < together }) {
                slot.column = AllDayRow.pack(slot.top, end, into: &columns)
                slot.left = placed[row.lowerBound].left
                slot.stacked = placed[row.lowerBound].stacked
                placed.append(slot)
                row = row.lowerBound..<placed.count
            } else {
                columns = [end]
                slot.left = min(inset, deepest)
                slot.stacked = !under.isEmpty
                placed.append(slot)
                row = placed.count - 1..<placed.count
            }
            let left = placed[row.lowerBound].left
            let room = 1 - left
            let crowded = Double(columns.count) * readable > room
            let shown = crowded ? max(1, Int((room - fold) / readable)) : columns.count
            let share = crowded ? (room - fold) / Double(shown) : room / Double(shown)
            for index in row where !placed[index].joined {
                let column = placed[index].column
                placed[index].folded = crowded && column >= shown
                placed[index].row = row.lowerBound
                placed[index].width = placed[index].folded ? fold : share
                placed[index].left = left + share * Double(min(column, shown))
            }
        }
        return placed
    }
}

private struct FadesWhenOver: ViewModifier {
    let end: Date

    func body(content: Content) -> some View {
        TimelineView(.explicit([end])) { _ in content.opacity(end <= .now ? CalendarEvent.over : 1) }
    }
}

extension View {
    func fadesWhenOver(_ event: CalendarEvent) -> some View { modifier(FadesWhenOver(end: event.end)) }
}

struct Slot {
    let event: CalendarEvent
    let top: Double
    let bottom: Double
    var column = 0
    var left = 0.0
    var width = 1.0
    var stacked = false
    var folded = false
    var joined = false
    var row = 0
}

private struct Fold {
    let row: Int
    let count: Int
    let top: Double
    let bottom: Double
    let left: Double
    let width: Double
}

private struct Listed: Identifiable {
    let day: Date
    let point: CGPoint

    var id: Date { day }
}
