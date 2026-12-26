import SwiftUI

struct AppleTabs: UIViewRepresentable {
    private static let margin: CGFloat = 21

    let panes: Panes
    let size: CGSize
    let titled: Bool
    let day: Int

    static func framed(_ panes: Panes, size: CGSize, titled: Bool, day: Int) -> some View {
        AppleTabs(panes: panes, size: size, titled: titled, day: day)
            .frame(width: size.width + 2 * margin, height: size.height + margin)
            .padding(EdgeInsets(top: 0, leading: -margin, bottom: -margin, trailing: -margin))
    }

    func makeCoordinator() -> Coordinator { Coordinator(panes: panes) }

    func makeUIView(context: Context) -> UITabBar {
        let bar = UITabBar()
        bar.delegate = context.coordinator
        bar.tintColor = UIColor(Color.violet)
        return bar
    }

    func updateUIView(_ bar: UITabBar, context: Context) {
        if bar.items == nil || context.coordinator.titled != titled || context.coordinator.day != day {
            context.coordinator.titled = titled
            context.coordinator.day = day
            bar.items = Panes.Tab.allCases.map(item)
        }
        let selected = titled ? bar.items?[Int(panes.tab.rawValue)] : nil
        if bar.selectedItem !== selected { bar.selectedItem = selected }
    }

    private func item(_ tab: Panes.Tab) -> UITabBarItem {
        let scale = titled ? 1 : 0.82
        let item = UITabBarItem(title: titled ? tab.title : nil, image: TabIcon.image(tab, day: day, selected: !titled, scale: scale),
                                selectedImage: TabIcon.image(tab, day: day, selected: true, scale: scale))
        item.tag = Int(tab.rawValue)
        item.accessibilityLabel = tab.title
        for state in [UIControl.State.normal, .selected] {
            item.setTitleTextAttributes([.font: UIFont.allo(11, weight: 600)], for: state)
        }
        return item
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITabBar, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    final class Coordinator: NSObject, UITabBarDelegate {
        private let panes: Panes
        var titled = false
        var day = 0

        init(panes: Panes) { self.panes = panes }

        func tabBar(_ bar: UITabBar, didSelect item: UITabBarItem) {
            if titled, let tab = Panes.Tab(rawValue: CGFloat(item.tag)) {
                panes.go(to: tab)
            } else {
                Task { bar.selectedItem = nil }
            }
        }
    }
}
