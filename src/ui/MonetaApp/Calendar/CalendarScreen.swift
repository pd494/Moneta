import Moneta
import SwiftUI

enum CalendarMode: String, CaseIterable {
    case agenda = "List"
    case day = "Day"
    case threeDays = "3 days"
    case week = "Week"
    case month = "Month"

    @MainActor var name: String { self == .threeDays ? "\(step) days" : rawValue }

    @MainActor var step: Int {
        switch self {
        case .day: 1
        case .threeDays: preferences.saved.customDays
        case .agenda, .week, .month: 7
        }
    }

    var pages: Bool { self != .agenda && self != .month }
}

struct CalendarScreen: View {
    @AppStorage("calendarMode") private var mode = CalendarMode.month
    @State private var selected = Calendar.current.startOfDay(for: .now)
    @State private var shown = Date.now
    @State private var settings = false
    @State private var searching = false
    @State private var managingCalendars = false
    @State private var reviewingWeek = false
    @State private var sharingTimes = false
    @State private var planning = false
    @State private var jumps = 0
    @State private var jumping = false
    @State private var panes = Panes()
    @State private var space = PaneSpace()
    @Environment(\.roomy) private var roomy
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        screen
            .overlay { cards.environment(\.paneSpace, space) }
            .animation(.fade, value: searching)
            .animation(.settle, value: settings)
            .modifier(Haptics(settings: settings))
            .modifier(AlertedEvents())
            .scopeQuestion()
            .guestQuestion()
            .overlay(alignment: .bottom) { toast }
            .animation(.pop, value: eventStore.failure)
            .animation(.pop, value: eventStore.undoable)
            .background(Color.canvas)
            .hotReload()
    }

    private var loaded: some View {
        layout
            .overlay { CarriedTodo() }
            .task(id: phase) { if phase == .active { await eventStore.load() } }
            .task(id: phase) { if phase == .active { await todoStore.load() } }
            .onChange(of: phase) { if phase == .active { healthStore.refresh() } }
            .task(id: phase) { if phase == .active { await issueStore.showSaved(); await accountStore.load(); await AppleCredential.signOutIfRevoked(); await issueStore.load() } }
            .animation(.fade, value: accountStore.needsCalendar)
            .onChange(of: phase) { if phase == .background { eventStore.finishInBackground() } }
    }

    private var screen: some View {
        loaded
            .task {
                for await _ in NotificationCenter.default.notifications(named: .NSSystemTimeZoneDidChange) {
                    let day = Calendar.current.dateComponents(in: eventStore.drawn.zone, from: selected)
                    eventStore.zoneChanged()
                    selected = Calendar.current.date(from: DateComponents(year: day.year, month: day.month, day: day.day))!
                }
            }
            .onOpenURL(perform: follow)
            .ignoresSafeArea(.keyboard)
            .onChange(of: eventStore.opened?.id) { _, opened in if opened != nil { (panes.adding, panes.naming) = (false, false) } }
            .onChange(of: eventStore.sketch?.start) { old, start in
                guard old != nil, eventStore.opened?.new == true, let start, !Calendar.current.isDate(start, inSameDayAs: selected) else { return }
                show(start)
            }
            .onChange(of: panes.returns) { show(.now) }
            .onChange(of: mode) { old, _ in if !old.pages, let day = browsed { selected = day } }
            .onChange(of: eventStore.weekStart) { if !mode.pages, let day = browsed { selected = day } }
            .onChange(of: preferences.saved) { if !mode.pages, let day = browsed { selected = day } }
            .onChange(of: todoStore.finishedCount) { if !preferences.saved.finishedTodos { eventStore.redrawAll() } }
            .onChange(of: todoStore.checked) { eventStore.redrawAll() }
            .onChange(of: todoStore.blockChanges) { eventStore.redrawAll() }
    }

    private var layout: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let size = CGSize(width: proxy.size.width + insets.leading + insets.trailing, height: proxy.size.height + insets.top + insets.bottom)
            let space = PaneSpace(size: size, insets: insets, roomy: roomy, halfFolded: proxy.isHalfFolded)
            let corner = PaneLayout.corner * panes.opened
            PaneLayout(page: panes.page, split: panes.split, space: space) {
                pane(calendar.padding(.top, panes.inset(.calendar, in: space)).overlay(alignment: .bottom) { if mode == .agenda { fade } }.overlay(alignment: .bottomLeading) { today(in: space) }, .calendar, corner: corner, in: space)
                pane(TodoList(panes: panes, space: space, mode: $mode).overlay(alignment: .bottom) { fade }, .todos, corner: corner, in: space)
                TabBar(panes: panes, space: space, newEvent: newEvent, search: { searching = true })
                    .zIndex(2)
                if space.beside { SideSeam(panes: panes, space: space, newEvent: newEvent).zIndex(3) }
            }
            .background(Color.violet)
            .ignoresSafeArea()
            .onChange(of: space, initial: true) { old, space in arrange(space, from: old) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { followKeyboard($0, in: space) }
        }
    }

    private func arrange(_ new: PaneSpace, from old: PaneSpace) {
        let first = space == PaneSpace()
        space = new
        if first || (old.size, old.roomy) != (new.size, new.roomy) {
            if old.roomy || new.roomy { panes.fit(new) }
        } else if new.halfFolded, !old.halfFolded {
            withAnimation(reduceMotion ? .fade : .settle) { panes.fold(at: new.center) }
        }
    }

    private func pane(_ content: some View, _ tab: Panes.Tab, corner: CGFloat, in space: PaneSpace) -> some View {
        let sheet = tab != panes.tab
        let apart = 1 - (space.beside ? panes.opened : 0)
        return content
            .padding(.leading, space.insets.leading * (sheet ? apart : 1))
            .padding(.trailing, sheet ? space.insets.trailing : space.insets.trailing * apart)
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity)
            .background(Color.canvas)
            .clipShape(rounded(corner, sheet: sheet, in: space))
            .zIndex(sheet ? 1 : 0)
            .modifier(Away(hidden: panes.isAway(tab)))
    }

    @ViewBuilder private var cards: some View {
        if searching {
            SearchScreen(showTodos: showTodos) { searching = false }
                .transition(.opacity)
        }
        OpenedEvent()
        if let opened = todoStore.opened { TodoEditor(todo: opened).id(opened.id) }
        if let opened = healthStore.opened { HealthCard(entry: opened).id(opened.id) }
        if settings {
            SettingsScreen { settings = false }
                .transition(reduceMotion ? .opacity : .move(edge: .trailing))
        }
    }

    private var calendar: some View {
        VStack(spacing: 0) {
            header
            if accountStore.needsCalendar { ConnectCalendar().transition(.opacity) }
            Group {
                switch mode {
                case .day: DayView(selected: $selected)
                case .threeDays, .week: WeekView(selected: $selected, step: mode.step).id([mode.rawValue, "\(mode.step)"])
                case .agenda: Agenda(selected: selected, shown: $shown)
                case .month:
                    MonthView(selected: selected, shown: $shown) { open($0) }
                        .modifier(PaneSwipe(panes: panes, from: .calendar, mode: $mode) { eventStore.opened == nil })
                }
            }
            .id(eventStore.drawn.zone)
            .id(CalendarLook(preferences.saved))
            .id(mode == .day ? nil : eventStore.weekStart)
            .animation(.fade, value: mode)
            .keyframeAnimator(initialValue: 1.0, trigger: jumps) { $0.opacity($1) } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: 0.15, timingCurve: .easeOut)
            }
        }
    }

    private var fade: some View {
        LinearGradient(stops: [.init(color: .canvas.opacity(0), location: 0), .init(color: .canvas.opacity(0.9), location: 0.4), .init(color: .canvas, location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: TabBar.clearance + TabBar.grabber)
            .opacity(1 - panes.opened)
            .allowsHitTesting(false)
    }

    private func today(in space: PaneSpace) -> some View {
        ZStack {
            if away {
                Button { show(.now) } label: {
                    Text("Today")
                        .font(.allo(14, weight: 600))
                        .foregroundStyle(Color.violetInk)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .background(Color.canvas, in: .capsule)
                .padding(.vertical, 4)
                .contentShape(.rect)
                .transition(.opacity)
            }
        }
        .animation(.fade, value: away)
        .padding(.leading, TimeGrid.edge)
        .padding(.bottom, panes.isSplit ? (space.beside || panes.tab == .todos ? space.insets.bottom + 8 : 24) : space.bar + TabBar.height / 2 + 8)
    }

    private var toast: some View {
        ZStack(alignment: .bottom) {
            if let undoable = eventStore.undoable {
                Toast(text: undoable.text, shown: .seconds(5), trigger: undoable, undo: eventStore.undo) { eventStore.undoable = nil }
            } else if let message = eventStore.failure {
                Toast(text: message, shown: .seconds(3), trigger: message) { eventStore.failure = nil }
            }
        }
        .padding(.bottom, TabBar.height + 20)
    }

    private func followKeyboard(_ note: Notification, in space: PaneSpace) {
        guard let keyboard = note.keyboardHeight else { return }
        let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        withAnimation(.timingCurve(0.38, 0.7, 0.125, 1, duration: duration)) {
            if keyboard > 0, !space.beside, panes.adding || panes.naming {
                panes.lift(to: space.split(showing: keyboard + TodoList.typingHeight))
            } else {
                panes.lower()
            }
        }
    }

    private func follow(_ link: URL) {
        guard let link = WidgetLink(link) else { return }
        if case .join(let id) = link { return liveEvents.join(id) }
        popups.dismiss()
        (settings, searching, managingCalendars, reviewingWeek, sharingTimes, planning, jumping) = (false, false, false, false, false, false, false)
        switch link {
        case .day(let day):
            panes.go(to: .calendar)
            open(day)
        case .todos: panes.go(to: .todos)
        case .event(let id):
            guard let event = liveEvents.event(id) else { return }
            panes.go(to: .calendar)
            open(event.start)
            eventAlerts.tapped = event.spot
        case .join: break
        }
    }

    private func open(_ day: Date) {
        selected = Calendar.current.startOfDay(for: day)
        shown = day
        mode = .day
    }

    private func showTodos() {
        todoStore.selected = Category.all.id
        searching = false
        panes.go(to: .todos)
    }

    private func show(_ moment: Date) {
        let day = Calendar.current.startOfDay(for: moment)
        let pages = abs(selected.timeIntervalSince(day)) / 86400 / Double(mode.step)
        withAnimation(mode.pages && pages < 3 ? .settle : nil) { selected = day }
        if mode.pages && pages >= 3 { jumps += 1 }
        shown = moment
    }

    private var browsed: Date? {
        let calendar = Calendar.current
        return calendar.isDate(selected, equalTo: shown, toGranularity: .month) ? nil : calendar.dateInterval(of: .month, for: shown)!.start
    }

    private func newEvent() {
        let calendar = Calendar.current
        let day = mode.pages ? selected : browsed ?? selected
        let start = calendar.isDateInToday(day)
            ? calendar.nextDate(after: .now, matching: DateComponents(minute: calendar.component(.minute, from: .now) < 30 ? 30 : 0), matchingPolicy: .nextTime)!
            : calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)!
        guard eventStore.draft(at: start) else {
            if !accountStore.wantsCalendar { eventStore.failure = "There's no calendar to add events to." }
            return
        }
        selected = calendar.startOfDay(for: start)
    }

    private func rounded(_ corner: CGFloat, sheet: Bool, in space: PaneSpace) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: sheet ? corner : 0,
                               bottomLeadingRadius: sheet == space.beside ? corner : 0,
                               bottomTrailingRadius: sheet ? 0 : corner,
                               topTrailingRadius: sheet == space.beside ? 0 : corner, style: .continuous)
    }

    private var header: some View {
        bar
            .padding(.horizontal, 16)
            .padding(.vertical, 1)
            .contentShape(.rect)
            .modifier(SplitPull(panes: panes, space: space, axis: .vertical, under: .calendar))
            .sheet(isPresented: $managingCalendars) { CalendarsSheet() }
            .sheet(isPresented: $reviewingWeek) { YourWeek(day: mode.pages ? selected : shown) }
            .sheet(isPresented: $sharingTimes) { FreeTimes() }
            .sheet(isPresented: $planning) { PlanTodos() }
    }

    private var bar: some View {
        let title = mode.pages ? selected : shown
        return HStack(spacing: 8) {
            ProfileButton { settings = true }
                .frame(width: TimeGrid.rail - TimeGrid.edge - 8, alignment: .leading)
            Button { jumping = true } label: { monthTitle(title).contentShape(.rect) }
            .buttonStyle(PressStyle())
            .accessibilityHint("Goes to a date")
            .popover(isPresented: $jumping) {
                JumpToDate(day: title) { day in
                    jumping = false
                    show(day)
                }
            }
            .keyframeAnimator(initialValue: 1.0, trigger: title.formatted(.dateTime.month().year())) { content, progress in
                content.opacity(progress).offset(y: reduceMotion ? 0 : 6 * (1 - progress))
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: 0.2, timingCurve: .easeOut)
            }
            Spacer(minLength: 0)
            if panes.isSplit {
                Button { searching = true } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.cardInk)
                        .frame(width: 30, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Search")
            }
            PopupMenu(groups: { views }) {
                HStack(spacing: 4) {
                    Text(mode.name)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .font(.allo(14, weight: 600))
                .foregroundStyle(Color.cardInk)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Color.cardInk.opacity(0.06), in: .capsule)
                .padding(.vertical, 7)
                .contentShape(.capsule)
            }
        }
    }

    private var away: Bool {
        guard mode.pages else { return !Calendar.current.isDate(shown, equalTo: .now, toGranularity: .month) }
        return page(containing: selected, step: mode.step) != page(containing: .now, step: mode.step)
    }

    private var views: [[PopupChoice]] {
        let modes = CalendarMode.allCases.map { mode in PopupChoice(title: mode.name, on: mode == self.mode) { self.mode = mode } }
        let calendars = PopupChoice(title: "Calendars", symbol: "calendar") { managingCalendars = true }
        let week = PopupChoice(title: "Your week", symbol: "chart.bar") { reviewingWeek = true }
        let free = PopupChoice(title: "Share free times", symbol: "clock.badge.checkmark") { sharingTimes = true }
        let plan = PopupChoice(title: "Plan to-dos", symbol: "checklist") { planning = true }
        return [modes, eventStore.loaded.calendars.isEmpty ? [week] : eventStore.home == nil ? [calendars, week, free] : [calendars, week, plan, free]]
    }

    private func monthTitle(_ date: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(date.formatted(.dateTime.month(.abbreviated)))
                .foregroundStyle(Color.cardInk)
            Text(date.formatted(.dateTime.year()))
                .foregroundStyle(Color.muted)
        }
        .font(.allo(24, weight: 700))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

private struct Away: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .animation(hidden ? .linear(duration: 0.01).delay(0.5) : nil, value: hidden)
    }
}

private struct CalendarLook: Hashable {
    let weekends: Bool
    let weekNumbers: Bool
    let fadesPast: Bool
    let roomyShortEvents: Bool
    let otherCalendar: OtherCalendar

    init(_ saved: Preferences.Saved) {
        weekends = saved.weekends
        weekNumbers = saved.weekNumbers
        fadesPast = saved.fadesPast
        roomyShortEvents = saved.roomyShortEvents
        otherCalendar = saved.otherCalendar
    }
}

private struct Haptics: ViewModifier {
    let settings: Bool

    private var event: String? {
        guard let opened = eventStore.opened, !opened.new else { return nil }
        return opened.id
    }

    private var card: String? { event ?? todoStore.opened?.id ?? healthStore.opened?.id ?? (settings ? "settings" : nil) }

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.impact(weight: .light), trigger: card, condition: appears)
            .sensoryFeedback(.error, trigger: eventStore.failure, condition: replaces)
            .sensoryFeedback(.impact(flexibility: .soft), trigger: todoStore.finishes)
    }

    nonisolated private func appears(_ old: String?, _ new: String?) -> Bool { old == nil && new != nil }

    nonisolated private func replaces(_ old: String?, _ new: String?) -> Bool { new != nil }
}

// On its own, so a card that waits hidden isn't redrawn with every step of a drag.
private struct OpenedEvent: View {
    var body: some View {
        if let opened = eventStore.opened ?? eventStore.ready { EventEditor(opened: opened).id(opened.id) }
    }
}
