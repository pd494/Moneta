import SwiftUI

struct EvenRows<Rows: View>: View {
    let fill: CGFloat
    @Binding var natural: CGFloat
    @ViewBuilder let rows: Rows

    var body: some View {
        Spread(fill: fill) {
            rows
            Color.clear
                .layoutValue(key: Ruler.self, value: true)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { tall in
                    withAnimation(natural > 0 ? .change : nil) { natural = tall }
                }
                .accessibilityHidden(true)
        }
        .hotReload()
    }
}

private struct Ruler: LayoutValueKey {
    static let defaultValue = false
}

private struct Spread: Layout {
    private static let widest: CGFloat = 24

    let fill: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let heights = heights(of: subviews, width: width)
        return CGSize(width: width, height: heights.reduce(0) { $0 + $1 + gap(after: $1, in: heights) })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = heights(of: subviews, width: bounds.width)
        var y = bounds.minY
        for (subview, height) in zip(subviews, heights) {
            if subview[Ruler.self] {
                subview.place(at: bounds.origin, proposal: ProposedViewSize(width: 0, height: heights.reduce(0, +)))
            } else {
                subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
                y += height + gap(after: height, in: heights)
            }
        }
    }

    private func heights(of subviews: Subviews, width: CGFloat) -> [CGFloat] {
        subviews.map { $0[Ruler.self] ? 0 : $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    }

    private func gap(after height: CGFloat, in heights: [CGFloat]) -> CGFloat {
        guard height > 0 else { return 0 }
        let free = fill - heights.reduce(0, +)
        return min(max(0, free / CGFloat(heights.count { $0 > 0 })), Self.widest)
    }
}
