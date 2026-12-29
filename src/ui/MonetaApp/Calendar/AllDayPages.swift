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
        let shown = (share > 0.001 ? [first, first + 1] : [first]).map(row)
        let heights = shown.map { max(lane, AllDayRow.height($0.bars, lane: lane, collapsed: $0.collapsed, less: $0.less)) }
        ZStack(alignment: .topLeading) {
            ForEach(shown, id: \.page) { row in
                AllDayRow(bars: row.bars, width: dayWidth, height: lane, collapsed: row.collapsed, less: row.less, toggle: toggle, narrow: step > 1)
                    .offset(x: (CGFloat(row.page) - position) * pageWidth)
            }
        }
        .frame(height: heights[0] + (heights[heights.count - 1] - heights[0]) * share, alignment: .top)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .clipped()
    }

    private func row(_ page: Int) -> (page: Int, bars: [AllDayRow.Bar], collapsed: Bool, less: Bool) {
        let days = columns(of: page, step: step)
        let bars = AllDayRow.bars(days.flatMap(eventStore.events), across: days)
        let folds = AllDayRow.folds(bars)
        return (page, bars, folds && !open, folds && open && step == 1)
    }
}
