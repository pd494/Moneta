import SwiftUI

struct TabBar: View {
    nonisolated static let height: CGFloat = 62
    nonisolated static let clearance: CGFloat = 110
    nonisolated static let grabber: CGFloat = 16
    nonisolated static let rise = height / 2 + 8.5
    private static let tabs: CGFloat = 188
    private static let gap: CGFloat = 8
    private static let grab = EdgeInsets(top: 0, leading: 0, bottom: 15, trailing: 0)
    static let side = (tabs + height) / 2 + gap

    let panes: Panes
    let space: PaneSpace
    let newEvent: () -> Void
    let search: () -> Void
    @State private var choosing = false
    @State private var day = Calendar.current.component(.day, from: .now)
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if !space.beside { handle.modifier(Lift(split: panes.split)) }
            Group {
                GlassTabs(panes: panes, day: day, enabled: !panes.pulling && !choosing)
                    .id(liveDesign.version)
                    .frame(width: Self.tabs)
                    .opacity(choosing ? 0 : 1)
                    .accessibilityHidden(choosing)
                GlassEffectContainer(spacing: Self.gap / 2) {
                    ZStack {
                        if choosing {
                            choice.frame(width: Self.tabs, height: Self.height)
                                .glassEffect(.regular.interactive(), in: .capsule)
                        }
                        find.offset(x: -Self.side)
                        add.offset(x: Self.side)
                    }
                }
            }
            .modifier(Fade(split: panes.split))
            .allowsHitTesting(!panes.isSplit)
            .accessibilityHidden(panes.isSplit)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .animation(reduceMotion ? nil : .change, value: choosing)
        .modifier(SplitPull(panes: panes, space: space, axis: .vertical, grab: Self.grab))
        .onChange(of: choosing) { _, choosing in if choosing { eventStore.prepare() } else { eventStore.unprepare() } }
        .onChange(of: panes.pulling) { if panes.pulling { choosing = false } }
        .onChange(of: panes.tab) { choosing = false }
        .sensoryFeedback(.selection, trigger: panes.tab)
        .sensoryFeedback(.impact(weight: .light), trigger: panes.isSplit)
        .task {
            for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged) {
                day = Calendar.current.component(.day, from: .now)
            }
        }
        .hotReload()
    }

    private var handle: some View {
        SplitHandle(panes: panes, space: space, newEvent: newEvent)
            .frame(width: 36, height: 5)
            .frame(width: 120, height: 2 * Self.grabber)
            .contentShape(.rect)
    }

    private var choice: some View {
        HStack(spacing: 0) {
            option("Event", .calendar, pick: newEvent)
            Color.cardInk.opacity(0.12).frame(width: 1, height: 22)
            option("To-do", .todos) { panes.adding = true }
        }
    }

    private func option(_ title: String, _ tab: Panes.Tab, pick: @escaping () -> Void) -> some View {
        Button {
            choosing = false
            pick()
        } label: {
            HStack(spacing: 6) {
                Image(uiImage: TabIcon.image(tab, on: true, day: day, dark: scheme == .dark))
                    .resizable()
                    .frame(width: 24, height: 25.7)
                    .accessibilityHidden(true)
                Text(title).font(.allo(15, weight: 600)).fixedSize()
            }
            .foregroundStyle(Color.cardInk)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New \(title.lowercased())")
    }

    private var find: some View {
        Button {
            choosing = false
            search()
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.cardInk)
                .frame(width: Self.height, height: Self.height)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Search")
    }

    private var add: some View {
        NewButton(size: Self.height, turned: choosing) {
            if panes.tab == .todos { panes.adding = true } else { choosing.toggle() }
        }
        .accessibilityLabel(choosing ? "Cancel" : panes.tab == .todos ? "New to-do" : "New")
    }
}

struct SplitNewTodo: View {
    private static let size: CGFloat = 52
    private static let aboveSeam: CGFloat = 24

    let panes: Panes
    let space: PaneSpace

    private var busy: Bool { panes.adding || panes.naming || panes.pulling || todoStore.carried != nil || todoStore.sliding != nil }

    var body: some View {
        let shown = busy ? 0 : panes.opened
        Group {
            if panes.opened > 0 {
                NewButton(size: Self.size) { panes.adding = true }
                    .accessibilityLabel("New to-do")
                    .opacity(shown)
                    .allowsHitTesting(shown > 0.5)
                    .accessibilityHidden(shown <= 0.5)
                    .padding(.trailing, TodoList.side)
                    .padding(.bottom, space.beside || panes.tab != .todos ? max(space.insets.bottom + 8, TodoList.side) : Self.aboveSeam)
                    .animation(.fade, value: busy)
            }
        }
        .hotReload()
    }
}

private struct NewButton: View {
    let size: CGFloat
    var turned = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white)
                .rotationEffect(.degrees(turned ? 45 : 0))
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(Color.violet).interactive(), in: .circle)
        .hotReload()
    }
}

private struct Lift: ViewModifier, Animatable {
    var split: CGFloat

    nonisolated var animatableData: CGFloat {
        get { split }
        set { split = newValue }
    }

    func body(content: Content) -> some View {
        content.offset(y: -TabBar.rise * (1 - Panes.opened(split)))
    }
}

private struct Fade: ViewModifier, Animatable {
    var split: CGFloat

    nonisolated var animatableData: CGFloat {
        get { split }
        set { split = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(max(0, 1 - 4 * Panes.opened(split)))
    }
}
