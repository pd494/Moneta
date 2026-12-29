import SwiftUI

struct PaneSpace: Equatable {
    static let narrowest: CGFloat = 300
    private static let closest: CGFloat = 124
    private static let margin: CGFloat = 12
    private static let tallCard: CGFloat = 500

    var size = CGSize.zero
    var insets = EdgeInsets()
    var roomy = false
    var halfFolded = false

    var beside: Bool { roomy && size.width > size.height }
    var top: CGFloat { max(insets.top, Self.margin) }
    var bar: CGFloat { max(insets.bottom, Self.margin) + TabBar.height / 2 }
    var travel: CGFloat { beside ? size.width : size.height - bar - insets.top - TabBar.height / 2 - TabBar.grabber }

    var limits: ClosedRange<CGFloat> {
        guard beside else { return Panes.lowest...max(Panes.lowest, 1 - Self.closest / travel) }
        let low = (Self.narrowest + insets.trailing) / travel
        return low...max(low, 1 - (Self.narrowest + insets.leading) / travel)
    }

    var center: CGFloat { roomy && !beside ? (size.height / 2 - bar) / travel : 0.5 }

    var cardWidth: CGFloat { beside ? size.width / 2 - insets.trailing : roomy ? Self.tallCard : .infinity }

    func split(showing shown: CGFloat) -> CGFloat {
        min((shown + PaneLayout.gap / 2 - bar) / travel, limits.upperBound)
    }
}

extension EnvironmentValues {
    @Entry var paneSpace = PaneSpace()

    var roomy: Bool { horizontalSizeClass == .regular && verticalSizeClass == .regular }
}

extension CGFloat {
    static let readable: CGFloat = 600
}

extension GeometryProxy {
    var isHalfFolded: Bool {
        if #available(iOS 27.1, *) { !reservedRegions(kind: .division).isEmpty } else { false }
    }
}

struct CardPlace: ViewModifier {
    @Environment(\.paneSpace) private var space

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: space.cardWidth)
            .frame(maxWidth: .infinity, alignment: space.beside ? .trailing : .center)
    }
}
