import SwiftUI

struct AllDayPages: View {
    let turn: ScrollOffset
    let page: Int
    let step: Int
    let pageWidth: CGFloat
    let dayWidth: CGFloat
    let lane: CGFloat
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        let position = abs(turn.x - CGFloat(page)) < 1.5 ? turn.x : CGFloat(page)
        let first = Int(position.rounded(.down))
        let share = position - CGFloat(first)
        let shown = (share > 0.001 ? [first, first + 1] : [first]).map { (page: $0, bars: bars(on: $0)) }
        let heights = shown.map { height(of: $0.bars) }
        ZStack(alignment: .topLeading) {
            ForEach(shown, id: \.page) { item in
                let folds = AllDayRow.laneCount(item.bars) > AllDayRow.collapsedLanes
                AllDayRow(bars: item.bars, width: dayWidth, height: lane, collapsed: folds && !open,
                          less: folds && open && step == 1, toggle: toggle, narrow: step > 1)
                    .offset(x: (CGFloat(item.page) - position) * pageWidth)
            }
        }
        .frame(height: heights[0] + (heights[heights.count - 1] - heights[0]) * share, alignment: .top)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .clipped()
    }

    private func bars(on page: Int) -> [AllDayRow.Bar] {
        let days = columns(of: page, step: step)
        return AllDayRow.bars(days.flatMap(eventStore.events), across: days)
    }

    private func height(of bars: [AllDayRow.Bar]) -> CGFloat {
        let folds = AllDayRow.laneCount(bars) > AllDayRow.collapsedLanes
        return max(lane, AllDayRow.height(bars, lane: lane, gap: 2, collapsed: folds && !open, less: folds && open && step == 1))
    }
}
