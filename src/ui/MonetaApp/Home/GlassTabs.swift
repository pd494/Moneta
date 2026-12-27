import SwiftUI
import UIKit

struct GlassTabs: UIViewRepresentable {
    let panes: Panes
    let day: Int
    let enabled: Bool

    func makeCoordinator() -> Picker { Picker(panes: panes) }

    func makeUIView(context: Context) -> TabHost {
        let host = TabHost()
        host.bar.delegate = context.coordinator
        return host
    }

    func updateUIView(_ host: TabHost, context: Context) {
        host.show(selected: panes.opened > 0.5 ? nil : panes.tab, day: day)
        host.isUserInteractionEnabled = enabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TabHost, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    final class Picker: NSObject, UITabBarDelegate {
        private let panes: Panes

        init(panes: Panes) {
            self.panes = panes
        }

        func tabBar(_ bar: UITabBar, didSelect item: UITabBarItem) {
            if panes.isSplit {
                bar.selectedItem = nil
            } else if let tab = Panes.Tab(rawValue: CGFloat(item.tag)) {
                panes.go(to: tab)
            }
        }
    }
}

final class TabHost: UIView {
    let bar = UITabBar()
    private var drawn: (split: Bool, day: Int)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        bar.tintColor = UIColor(Color.violet)
        bar.items = Panes.Tab.allCases.map { tab in
            let item = UITabBarItem(title: nil, image: nil, tag: Int(tab.rawValue))
            item.accessibilityLabel = tab.title
            return item
        }
        addSubview(bar)
    }

    required init?(coder: NSCoder) { nil }

    func show(selected: Panes.Tab?, day: Int) {
        let split = selected == nil
        if drawn?.split != split || drawn?.day != day {
            drawn = (split, day)
            for (item, tab) in zip(bar.items ?? [], Panes.Tab.allCases) {
                item.title = split ? nil : tab.title
                item.image = TabIcon.image(tab, on: split, day: day)
                item.selectedImage = TabIcon.image(tab, on: true, day: day)
            }
            setNeedsLayout()
        }
        let item = selected.flatMap { bar.items?[Int($0.rawValue)] }
        if bar.selectedItem !== item { bar.selectedItem = item }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        bar.transform = .identity
        bar.frame = bounds
        bar.layoutIfNeeded()
        guard let inset = glass else { return }
        bar.frame = CGRect(x: -inset.minX, y: -inset.minY, width: 2 * bounds.width - inset.width, height: 2 * bounds.height - inset.height)
        bar.layoutIfNeeded()
        guard let pill = glass else { return }
        let scale = min(bounds.width / pill.width, bounds.height / pill.height)
        bar.center = CGPoint(x: bounds.midX + (bar.bounds.midX - pill.midX) * scale, y: bounds.midY + (bar.bounds.midY - pill.midY) * scale)
        bar.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    private var glass: CGRect? {
        bar.subviews
            .filter { !$0.isHidden && $0.bounds.width > bar.bounds.width * 0.4 && $0.bounds.height > 20 }
            .map(\.frame)
            .filter { bar.bounds.insetBy(dx: -1, dy: -1).contains($0) && $0.size != bar.bounds.size }
            .max { $0.width * $0.height < $1.width * $1.height }
    }
}
