import Moneta
import SwiftUI

enum CalendarMode: String, CaseIterable {
    case agenda = "List"
    case day = "Day"
    case threeDays = "3 days"
    case week = "Week"
    case month = "Month"

    var step: Int {
        switch self {
        case .day: 1
        case .threeDays: 3
        case .agenda, .week, .month: 7
        }
    }

    var pages: Bool { self != .agenda && self != .month }
}

struct CalendarScreen: View {
    private static let corner: CGFloat = 28

    @AppStorage("calendarMode") private var mode = CalendarMode.month
    @State private var selected = Calendar.current.startOfDay(for: .now)
    @State private var shown = Date.now
    @State private var settings = false
    @State private var searching = false
    @State private var managingCalendars = false
    @State private var reviewingWeek = false
    @State private var jumps = 0
    @State private var jumping = false
    @State private var panes = Panes()
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        screen
            .overlay { cards }
            .animation(.easeOut(duration: 0.18), value: searching)
            .modifier(Haptics(settings: settings))
            .modifier(AlertedEvents())
            .scopeQuestion()
            .guestQuestion()
            .overlay(alignment: .bottom) { toast }
            .animation(.spring(duration: 0.35, bounce: 0.2), value: eventStore.failure)
            .animation(.spring(duration: 0.35, bounce: 0.2), value: eventStore.deleted)
            .background(Color.canvas)
            .hotReload()
    }

    private var screen: some View {
        layout
            .overlay(alignment: .bottomLeading) { DesignSwitch().padding(.leading, 12).padding(.bottom, panes.isSplit ? 11 : TabBar.height + TabBar.grabber) }
            .overlay { CarriedTodo() }
            .offers(Divider.design, when: panes.isSplit)
            .offers(ProfileButton.place, when: !panes.isSplit && panes.tab == .calendar)
            .task(id: phase) { if phase == .active { await eventStore.load() } }
            .task(id: phase) { if phase == .active { await todoStore.load() } }
            .task(id: phase) { if phase == .active { await accountStore.load() } }
            .onChange(of: phase) { if phase == .background { eventStore.finishInBackground() } }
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
            .onChange(of: mode) { old, _ in if !old.pages { selectShownMonth() } }
            .onChange(of: eventStore.weekStart) { if !mode.pages { selectShownMonth() } }
    }

    private var layout: some View {
        GeometryReader { space in
            let insets = space.safeAreaInsets
            let height = space.size.height + insets.top + insets.bottom
            let corner = Self.corner * panes.opened
            let divider = Divider.current
            PaneLayout(page: panes.page, split: panes.split, divider: divider, insets: insets) {
                calendar
                    .padding(.top, panes.inset(.calendar, top: insets.top))
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                    .frame(maxWidth: .infinity)
                    .background(Color.canvas)
                    .clipShape(rounded(.calendar, corner))
                    .background { edge(.calendar, corner) }
                    .zIndex(panes.tab == .calendar ? 0 : 1)
                    .modifier(Away(hidden: panes.isAway(.calendar)))
                TodoList(panes: panes, top: insets.top, mode: $mode)
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                    .frame(maxWidth: .infinity)
                    .background(Color.canvas)
                    .clipShape(rounded(.todos, corner))
                    .background { edge(.todos, corner) }
                    .zIndex(panes.tab == .todos ? 0 : 1)
                    .modifier(Away(hidden: panes.isAway(.todos)))
                TabBar(panes: panes, travel: PaneLayout.travel(height, insets: insets), newEvent: newEvent)
                    .zIndex(2)
            }
            .background(Color.violet)
            .ignoresSafeArea()
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                followKeyboard(note, height: height, insets: insets)
            }
        }
    }

    @ViewBuilder private var cards: some View {
        if searching {
            SearchScreen(showTodos: showTodos) { searching = false }
                .transition(.opacity)
        }
        if let opened = eventStore.opened { EventEditor(opened: opened).id(opened.id) }
        if let opened = todoStore.opened { TodoEditor(todo: opened).id(opened.id) }
        if settings { SettingsCard { settings = false } }
    }

    private var calendar: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch mode {
                case .day: DayView(selected: $selected)
                case .threeDays, .week: WeekView(selected: $selected, step: mode.step).id(mode)
                case .agenda: Agenda(selected: selected, shown: $shown)
                case .month: MonthView(selected: selected, shown: $shown) { open($0) }
                }
            }
            .id(eventStore.drawn.zone)
            .id(mode == .day ? nil : eventStore.weekStart)
            .animation(.easeOut(duration: 0.2), value: mode)
            .keyframeAnimator(initialValue: 1.0, trigger: jumps) { $0.opacity($1) } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: 0.15, timingCurve: .easeOut)
            }
        }
    }

    private var toast: some View {
        ZStack(alignment: .bottom) {
            if let deleted = eventStore.deleted {
                Toast(text: "Event deleted", shown: .seconds(5), trigger: deleted, undo: eventStore.undoDelete) { eventStore.deleted = nil }
            } else if let message = eventStore.failure {
                Toast(text: message, shown: .seconds(3), trigger: message) { eventStore.failure = nil }
            }
        }
        .padding(.bottom, TabBar.height + 20)
    }

    private func followKeyboard(_ note: Notification, height: CGFloat, insets: EdgeInsets) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        let keyboard = max(0, height - end.minY)
        withAnimation(.timingCurve(0.38, 0.7, 0.125, 1, duration: duration)) {
            if keyboard > 0, panes.adding || panes.naming {
                panes.lift(to: PaneLayout.split(showing: keyboard + TodoList.typingHeight, of: height, divider: .current, insets: insets))
            } else {
                panes.lower()
            }
        }
    }

    private func follow(_ link: URL) {
        guard let link = WidgetLink(link) else { return }
        (settings, searching, managingCalendars, reviewingWeek, jumping) = (false, false, false, false, false)
        switch link {
        case .day(let day):
            panes.go(to: .calendar)
            open(day)
        case .todos: panes.go(to: .todos)
        }
    }

    private func open(_ day: Date) {
        selected = Calendar.current.startOfDay(for: day)
        shown = day
        mode = .day
    }

    private func selectShownMonth() {
        guard !Calendar.current.isDate(selected, equalTo: shown, toGranularity: .month) else { return }
        selected = Calendar.current.dateInterval(of: .month, for: shown)!.start
    }

    private func showTodos() {
        todoStore.selected = Category.all.id
        searching = false
        panes.go(to: .todos)
    }

    private func show(_ moment: Date) {
        let day = Calendar.current.startOfDay(for: moment)
        let pages = abs(selected.timeIntervalSince(day)) / 86400 / Double(mode.step)
        withAnimation(mode.pages && pages < 3 ? .easeOut(duration: 0.35) : nil) { selected = day }
        if mode.pages && pages >= 3 { jumps += 1 }
        shown = moment
    }

    private func newEvent() {
        let calendar = Calendar.current
        var day = selected
        if !mode.pages, !calendar.isDate(selected, equalTo: shown, toGranularity: .month) {
            day = calendar.dateInterval(of: .month, for: shown)!.start
        }
        let start = calendar.isDateInToday(day)
            ? calendar.nextDate(after: .now, matching: DateComponents(minute: calendar.component(.minute, from: .now) < 30 ? 30 : 0), matchingPolicy: .nextTime)!
            : calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)!
        guard eventStore.draft(at: start) else { return eventStore.failure = "There's no calendar to add events to." }
        selected = calendar.startOfDay(for: start)
    }

    private func rounded(_ tab: Panes.Tab, _ corner: CGFloat) -> UnevenRoundedRectangle {
        let upper = tab == panes.tab
        let foot = upper && Divider.current != .sheet ? corner : 0
        return UnevenRoundedRectangle(topLeadingRadius: upper ? 0 : corner, bottomLeadingRadius: foot, bottomTrailingRadius: foot, topTrailingRadius: upper ? 0 : corner, style: .continuous)
    }

    @ViewBuilder private func edge(_ tab: Panes.Tab, _ corner: CGFloat) -> some View {
        if Divider.current == .sheet, tab != panes.tab, panes.opened > 0 {
            rounded(tab, corner).fill(Color.canvas).shadow(color: .black.opacity(0.14 * panes.opened), radius: 14, y: -2)
        }
    }

    private var header: some View {
        bar
            .padding(.horizontal, 16)
            .padding(.vertical, 1)
            .sheet(isPresented: $managingCalendars) { CalendarsSheet() }
            .sheet(isPresented: $reviewingWeek) { YourWeek(day: mode.pages ? selected : shown) }
    }

    private var bar: some View {
        let title = mode.pages ? selected : shown
        return HStack(spacing: 8) {
            if ProfileButton.place.pick == 1 { ProfileButton { settings = true } }
            Button { jumping = true } label: {
                ViewThatFits(in: .horizontal) {
                    monthTitle(title, .wide)
                    monthTitle(title, .abbreviated)
                }
                .contentShape(.rect)
            }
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
            Button { searching = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.cardInk)
                    .frame(width: 30, height: 30)
                    .background(Color.cardInk.opacity(0.06), in: .circle)
                    .padding(.vertical, 7)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Search")
            Button("Today") { show(.now) }
            .font(.allo(14, weight: 600))
            .foregroundStyle(Color.violet)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color.violet.opacity(0.1), in: .capsule)
            .padding(.vertical, 7)
            .contentShape(.capsule)
            .buttonStyle(PressStyle())
            Menu {
                Picker("View", selection: $mode) {
                    ForEach(CalendarMode.allCases, id: \.self) { Text($0.rawValue) }
                }
                if !eventStore.loaded.calendars.isEmpty {
                    Button("Calendars", systemImage: "calendar") { managingCalendars = true }
                }
                Button("Your week", systemImage: "chart.bar") { reviewingWeek = true }
            } label: {
                HStack(spacing: 4) {
                    Text(mode.rawValue)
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
            if ProfileButton.place.pick == 0 { ProfileButton { settings = true } }
        }
    }

    private func monthTitle(_ date: Date, _ month: Date.FormatStyle.Symbol.Month) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(date.formatted(.dateTime.month(month)))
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

private struct Haptics: ViewModifier {
    let settings: Bool

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.impact(weight: .light), trigger: todoStore.opened?.id) { old, new in old == nil && new != nil }
            .sensoryFeedback(.impact(weight: .light), trigger: eventStore.opened?.id) { old, new in
                old == nil && new != nil && eventStore.opened?.new == false
            }
            .sensoryFeedback(.impact(weight: .light), trigger: settings) { _, open in open }
            .sensoryFeedback(.error, trigger: eventStore.failure) { _, failure in failure != nil }
    }
}
