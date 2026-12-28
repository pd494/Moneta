import SwiftUI

struct TabBar: View {
    enum Corner: Int {
        case empty, search, profile

        @MainActor static let design = Design("Bar", count: 3)
        @MainActor static var current: Corner { Corner(rawValue: design.pick) ?? .empty }
    }

    nonisolated static let height: CGFloat = 62
    nonisolated static let clearance: CGFloat = 110
    nonisolated static let grabber: CGFloat = 16
    private static let tabs: CGFloat = 188
    private static let gap: CGFloat = 8
    private static let side = (tabs + height) / 2 + gap

    let panes: Panes
    let space: PaneSpace
    let newEvent: () -> Void
    let search: () -> Void
    let settings: () -> Void
    @State private var choosing = false
    @State private var day = Calendar.current.component(.day, from: .now)
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var resting: CGFloat { max(0, 1 - 2 * panes.opened) }
    private var splitting: CGFloat { max(0, 2 * panes.opened - 1) }

    var body: some View {
        ZStack {
            if panes.opened > 0, !space.beside { seam.opacity(splitting).allowsHitTesting(panes.isSplit) }
            if !space.beside { handle.offset(y: -(Self.height / 2 + 8.5) * (1 - panes.opened) + (Seam.current == .sheet ? 10 * panes.opened : 0)) }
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
                        corner.offset(x: -Self.side)
                        add.offset(x: Self.side)
                    }
                }
            }
            .opacity(resting)
            .allowsHitTesting(!panes.isSplit)
            .accessibilityHidden(panes.isSplit)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .animation(reduceMotion ? nil : .change, value: choosing)
        .modifier(SplitPull(panes: panes, space: space, axis: .vertical))
        .onChange(of: panes.pulling) { if panes.pulling { choosing = false } }
        .sensoryFeedback(.selection, trigger: panes.tab)
        .sensoryFeedback(.impact(weight: .light), trigger: panes.isSplit)
        .task {
            for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged) {
                day = Calendar.current.component(.day, from: .now)
            }
        }
        .hotReload()
    }

    private var reach: CGFloat { Seam.current == .sheet ? 44 : 22 + Seam.current.gap / 2 }

    private var seam: some View {
        Color.clear
            .frame(height: reach)
            .contentShape(.rect)
            .frame(height: 44, alignment: .top)
            .overlay(alignment: .trailing) { if Seam.current == .next { next } }
    }

    private var next: some View {
        TimelineView(.everyMinute) { now in
            let event = eventStore.events(on: now.date).first { !$0.inAllDayRow && !$0.declined && $0.end > now.date }
            HStack(spacing: 5) {
                if let event {
                    Text(event.start > now.date ? EventForm.clock(event.start) : "Now").foregroundStyle(.white.opacity(0.7)).fixedSize()
                    Text(event.label).foregroundStyle(.white)
                } else {
                    Text("Nothing left today").foregroundStyle(.white.opacity(0.7))
                }
            }
            .font(.allo(12, weight: 600))
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        }
        .frame(width: 130, alignment: .trailing)
        .padding(.trailing, TodoList.side)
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

    @ViewBuilder private var corner: some View {
        switch Corner.current {
        case .empty: EmptyView()
        case .search:
            Button { leave(search) } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.cardInk)
                    .frame(width: Self.height, height: Self.height)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Search")
        case .profile:
            ProfileButton(size: 46, reach: Self.height, open: { leave(settings) })
                .glassEffect(.regular.interactive(), in: .circle)
        }
    }

    private func leave(_ open: () -> Void) {
        choosing = false
        open()
    }

    private var add: some View {
        Button { choosing.toggle() } label: {
            Image(systemName: "plus")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.cardInk)
                .rotationEffect(.degrees(choosing ? 45 : 0))
                .frame(width: Self.height, height: Self.height)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(choosing ? "Cancel" : "New")
    }
}
