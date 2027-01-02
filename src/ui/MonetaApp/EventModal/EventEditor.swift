import Moneta
import SwiftUI

struct EventEditor: View {
    enum Panel: Hashable {
        case start, end, zone, endZone, calendar, color, repeats, alerts, guests, place, due, category

        var picksZone: Bool { self == .zone || self == .endZone }
    }

    enum Field: Hashable { case title, zone, guests, place, call, notes, reply, step(String) }

    static let panelSettle = Duration.milliseconds(350)
    private static let keyboardPatience = Duration.seconds(1)
    private static let side: CGFloat = 8
    private static let titleSize: CGFloat = 22
    private static let shortest: CGFloat = 420
    private static let zonePage: CGFloat = 560

    let opened: EventStore.Opened
    private let rules: [String]
    @State private var initial: EventForm
    @State private var form: EventForm
    @State private var todo: Todo?
    @State private var initialTodo: TodoForm?
    @State private var todoForm: TodoForm?
    @State private var nextStep = TodoForm.Step(title: "")
    @State private var stepsOpen = false
    @State private var editing: Bool
    @State private var open: Panel?
    @State private var customRepeat = false
    @State private var typed = TypedSentence()
    @State private var closing: EventStore.Sketch?
    @State private var guestQuery = ""
    @State private var placeQuery = ""
    @State private var typedCall = ""
    @State private var titleHint = "New event"
    @State private var shown = false
    @State private var finished = false
    @State private var pull = CardPull()
    @State private var space = CGSize.zero
    @State private var keyboard: CGFloat
    @State private var keyboardCame = false
    @State private var headerHeight: CGFloat = 0
    @State private var rowsHeight: CGFloat = 0
    @State private var closedRowsHeight: CGFloat = 0
    @State private var actionsHeight: CGFloat = 0
    @State private var titleWidth: CGFloat = 0
    @State private var deleting = false
    @State private var choicesHeight: CGFloat = 0
    @State private var rowsBelow = false
    @State private var choicesBelow = false
    @AppStorage("tallEventCard") private var tall = true
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(opened: EventStore.Opened) {
        self.opened = opened
        let rules = eventStore.rules(of: opened.event)
        self.rules = rules
        let todo = Self.todo(of: opened)
        let form = Self.form(for: opened, rules: rules, todo: todo), todoForm = todo.map { Self.form(for: $0, titled: form.title) }
        _todo = State(initialValue: todo)
        _initialTodo = State(initialValue: todoForm)
        _todoForm = State(initialValue: todoForm)
        _initial = State(initialValue: form)
        _form = State(initialValue: opened.typed ?? opened.copied.map { form.copying($0, start: opened.times.start) } ?? form)
        _editing = State(initialValue: opened.new)
        _keyboard = State(initialValue: opened.new ? Keyboard.expected : 0)
    }

    private static func todo(of opened: EventStore.Opened) -> Todo? {
        opened.new || !eventStore.editable(opened.event) ? nil : todoStore.todo(opened.event.todo)
    }

    private static func form(for todo: Todo, titled title: String) -> TodoForm {
        var form = TodoForm(todo, steps: todoStore.steps(of: todo))
        form.title = title
        return form
    }

    private static func form(for opened: EventStore.Opened, rules: [String], todo: Todo?) -> EventForm {
        let defaults = eventStore.calendar(of: opened.event)?.defaultReminders ?? []
        var form = EventForm(opened.event, rules: rules, start: opened.times.start, defaults: defaults)
        if opened.new {
            form.visibility = .private
            if eventStore.calendar(of: opened.event)?.accessRole == .writerWithoutPrivateAccess { form.visibility = .default }
            form.busy = !opened.times.allDay
            let usual = preferences.saved
            form.rights = EventForm.GuestRights(change: usual.guestsCanChange, invite: usual.guestsCanInvite, seeOthers: usual.guestsCanSeeOthers)
        }
        if let todo {
            form.notes = opened.event.notes(of: todo)
            if rules.isEmpty { form.repeats = todo.cadence }
        }
        return form
    }

    // A new event's card is built while its block is still being dragged, so letting go only has to bring it up.
    private var waiting: Bool { eventStore.ready?.id == opened.id }
    private var owned: Bool { opened.new || eventStore.editable(opened.event) }
    private var editable: Bool { owned && editing }
    private var reopened: Bool { finished && !opened.new && eventStore.sketch != nil }
    private var changed: Bool { opened.new || eventChanged || finishedTodo != initialTodo }
    private var eventChanged: Bool { finishedForm != initial || moved }
    private var done: Bool { todo != nil && todoStore.isDone(opened.event) }

    private var finishedTodo: TodoForm? {
        guard var saved = todoForm?.finished(adding: nextStep) else { return nil }
        let form = finishedForm, now = times.wrappedValue, before = opened.times
        saved.title = form.title
        if form.notes != initial.notes { saved.notes = form.notes }
        if form.repeats != initial.repeats {
            saved.repeats = form.repeats
            if form.repeats != .never { saved.due = Due(now.start, timed: !now.allDay) }
        }
        let length = now.end.timeIntervalSince(now.start)
        if !opened.event.inSeries, !now.allDay, length != before.end.timeIntervalSince(before.start), length <= 86_400 { saved.minutes = Int(length / 60) }
        return saved
    }

    private var finishedForm: EventForm {
        var form = form
        let email = guestQuery.trimmingCharacters(in: .whitespaces).lowercased()
        if open == .guests, EventForm.Guest.isEmail(email), !form.guests.contains(where: { $0.email == email }) {
            form.guests.append(EventForm.Guest(email: email, name: email))
        }
        form.location = finishedPlace
        if let typedLink { form.location = MeetingLink.add(typedLink, to: form.location) }
        if opened.new { form.title = typed.title(of: form.title) }
        return form
    }

    private var finishedPlace: String {
        let place = placeQuery.trimmingCharacters(in: .whitespaces)
        return open == .place && !place.isEmpty ? MeetingLink.keep(from: form.location, in: MeetingLink.complete(place)) : form.location
    }

    private var typedLink: String? { form.callName == nil ? MeetingLink.read(typedCall) : nil }

    private var moved: Bool {
        let now = times.wrappedValue, before = opened.times
        return (now.start, now.end, now.allDay) != (before.start, before.end, before.allDay)
    }

    private var times: Binding<EventStore.Sketch> {
        Binding { waiting ? opened.times : eventStore.sketch ?? closing ?? opened.times } set: { new in
            if eventStore.sketch != nil { eventStore.sketch = new }
        }
    }

    private var firstDay: DateComponents {
        let times = times.wrappedValue
        return Calendar.current(in: form.zone(of: times)).dateComponents([.year, .month, .day, .weekday], from: times.start)
    }

    private var entry: CalendarListEntry? { eventStore.loaded.calendars.first { $0.id == form.calendar } }
    private var toneHex: String? {
        let kept = (form.color, form.calendar) == (initial.color, initial.calendar) ? opened.event.color : nil
        return EventForm.hex(form.color) ?? kept ?? entry?.backgroundColor
    }
    private var tone: Tone { Tone(hex: toneHex) }
    private var accent: Color { tone.faint }

    var body: some View {
        watched
            .sensoryFeedback(.selection, trigger: open)
            .hotReload()
    }

    private var watched: some View {
        ZStack(alignment: .bottom) {
            Dim(shown: shown, hole: opened.new && !opened.reveals, tap: leave)
                .ignoresSafeArea()
            card
                .padding(.horizontal, Self.side)
                .modifier(CardPlace())
                .padding(.bottom, lift)
                .modifier(PulledCard(pull: pull, shown: shown, away: away))
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(!finished && !waiting)
        .accessibilityHidden(waiting)
        .onGeometryChange(for: CGSize.self, of: \.size) { space = $0 }
        .ignoresSafeArea(.all, edges: .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification), perform: followKeyboard)
        .onAppear {
            if !waiting { withAnimation(reduceMotion ? .fade : .follow) { shown = true } }
        }
        .onChange(of: waiting) { _, waiting in if !waiting { reopen() } }
        .task(id: waiting) {
            guard opened.new, !waiting else { return }
            if focus == nil { focus = .title }
            try? await Task.sleep(for: Self.keyboardPatience)
            guard !Task.isCancelled, !keyboardCame, !finished else { return }
            withAnimation(.keyboard) { keyboard = 0 }
        }
        .onChange(of: reopened) { _, again in if again { reopen() } }
        .onChange(of: eventAlerts.tapped) { _, tapped in if tapped != nil { leave() } }
        .onOpenURL { if WidgetLink($0)?.leavesCard == true { leave() } }
        .onChange(of: form.title) { _, title in if typed.offer?.hasDetails != true { eventStore.sketch?.title = title } }
        .onChange(of: form.guests.isEmpty) { _, alone in
            if opened.new, !alone, preferences.saved.addsMeet { form.addCall(meet: !eventStore.isOutlook(form.calendar)) }
        }
        .onChange(of: blocks, initial: true) { _, blocks in if opened.new, !blocks { form.kind = .default } }
        .onChange(of: entry?.accessRole, initial: true) { _, role in
            if opened.new, role == .writerWithoutPrivateAccess, form.visibility == .private { form.visibility = .default }
        }
        .onChange(of: firstDay) { old, new in form.follow(from: old, to: new, initial: initial) }
        .onChange(of: times.wrappedValue.allDay) { _, allDay in if opened.new { form.follow(allDay: allDay) } }
        .onChange(of: toneHex) { _, hex in eventStore.sketch?.tone = Tone(hex: hex) }
    }

    private var away: CGFloat { max(height, Self.shortest) + lift + 20 }
    private var lift: CGFloat { keyboard > 0 ? keyboard + Self.side : 6 }
    private var room: CGFloat { space.height > 0 ? space.height - lift - Self.side : .infinity }
    private var guestRoom: CGFloat { max(132, room - headerHeight - closedRowsHeight - actionsHeight) }
    private var footer: CGFloat { keyboard > 0 ? 10 : 22 }
    private var content: CGFloat { headerHeight + rowsHeight + actionsHeight }
    private var page: Panel? { [.alerts, .repeats, .zone, .endZone].contains(open) ? open : nil }

    private var overKeyboard: Bool { editable && keyboard > 0 }

    private var height: CGFloat {
        if tall, overKeyboard, space.height > 0 { return room }
        if page?.picksZone == true { return min(max(content, Self.zonePage), room) }
        guard page == .repeats, choicesHeight > 0 else { return min(content, room) }
        let choices = SlidingPage<EmptyView, EmptyView>.header + choicesHeight + footer
        return min(customRepeat ? choices : max(choices, content), room)
    }

    private var card: some View {
        ZStack(alignment: .top) {
            main
                .offset(x: page == nil || reduceMotion ? 0 : -90)
                .accessibilityHidden(page != nil)
            if let page {
                ChoicesPage(form: $form, customRepeat: $customRepeat, moreBelow: $choicesBelow, height: $choicesHeight, panel: page,
                            times: times, ownZone: page == .endZone ? initial.endZone : initial.zone, footer: footer, tone: tone, focus: $focus, keepTyping: keepTyping,
                            back: { back(from: page) }, picked: { toggle(page) })
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    .zIndex(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .clipShape(shape)
        .rim(shape)
        .background { shape.fill(Color.card.shadow(.drop(color: .black.opacity(0.18), radius: 22, y: 14))) }
        .frame(height: height)
        .animation(.change, value: tall)
    }

    private var shape: UnevenRoundedRectangle { .card(atBottom: keyboard == 0) }

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { rows }
                        .padding(.horizontal, 12)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { rows in
                            if open == nil { closedRowsHeight = rows }
                            withAnimation(rowsHeight > 0 ? .change : nil) { rowsHeight = rows }
                        }
                }
                .tracksMoreBelow($rowsBelow)
                .overlay(alignment: .bottom) { BottomFade(visible: rowsBelow && content > room + 1) }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: form.notes) { if focus == .notes { proxy.scrollTo(NoteRow.scrollTarget) } }
                .onChange(of: focus) { _, field in
                    guard let target = scrollTarget(field) else { return }
                    if field == .call { form.location = finishedPlace }
                    if open == .guests || open == .place { withAnimation(.change) { open = nil } }
                    Task {
                        try? await Task.sleep(for: Self.panelSettle)
                        proxy.scrollTo(target)
                    }
                }
            }
            VStack(spacing: 0) {
                let invited = eventStore.canAnswer(opened.event)
                if invited {
                    InviteAnswer(answer: opened.event.myAnswer, note: opened.event.myNote, hidden: !owned && EventActions.hides(form.visibility), accent: accent, focus: $focus) { answer in
                        eventStore.respond(to: opened.event, answer)
                    } send: { note, sent in
                        guard let answer = opened.event.myAnswer else { return }
                        eventStore.respond(to: opened.event, answer, comment: note) { if $0 != nil { sent() } }
                    }
                }
                if owned || !invited {
                    EventActions(form: $form, owned: owned, blocks: blocks, menu: editing ? nil : menu(Color.muted, fill: Color.chipFill), usual: initial.visibility, tone: tone, toggle: toggle, edit: edit)
                        .padding(.horizontal, 12)
                }
            }
            .padding(.bottom, footer)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { actions in
                withAnimation(actionsHeight > 0 ? .change : nil) { actionsHeight = actions }
            }
        }
    }

    private func scrollTarget(_ field: Field?) -> String? {
        switch field {
        case .notes: NoteRow.scrollTarget
        case .call: CallRow.scrollTarget
        case .step(let id): id
        default: nil
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule()
                .fill(Color.grabber)
                .frame(width: 36, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .accessibilityHidden(true)
            titleRow.padding(.top, 8).fixedSize(horizontal: false, vertical: true)
            if opened.new { SentenceRow(typed: typed, form: $form, times: times) }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
        .background { Color.clear.contentShape(.rect).onTapGesture { dropKeyboard() } }
        .contentShape(.rect)
        .modifier(PullsCard(pull: pull, slides: true) { close(save: false) })
        .accessibilityElement(children: .contain)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { header in
            withAnimation(headerHeight > 0 ? .change : nil) { headerHeight = header }
        }
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            mark.besideTitle(Self.titleSize)
            Group {
                if editable {
                    TextField("", text: $form.title, prompt: Text(titleHint).font(.text(Self.titleSize, weight: 400)).foregroundStyle(Color.muted), axis: .vertical)
                        .fixedSize(horizontal: false, vertical: true)
                        .focused($focus, equals: .title)
                        .lineLimit(1...(keyboard > 0 ? 4 : 8))
                        .submitLabel(.done)
                        .accessibilityIdentifier("title")
                        .tints(opened.new ? typed.offer?.understood(from: times.wrappedValue.start) : nil, in: $form.title, color: accent.opacity(0.16), plain: $typed.plain)
                        .onReturn(in: $form.title) { _ in if !useSentence() { focus = nil } }
                } else {
                    CopyText(text: form.title.isEmpty ? "(No title)" : form.title, font: .text(Self.titleSize, weight: 600), accent: tone.ink, struck: opened.event.declined || done)
                }
            }
            .typed(in: .text(Self.titleSize, weight: 600), tint: accent)
            .alignmentGuide(.firstTextBaseline) { _ in UIFont.text(Self.titleSize, weight: 600).ascender }
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { titleWidth = $0 }
            .opacity(deleting ? 0 : 1)
            HStack(spacing: 8) {
                if owned {
                    if !opened.new { TitleTrash(name: todo == nil ? "event" : "to-do", titleWidth: titleWidth, wide: $deleting, delete: delete) }
                    if overKeyboard { heightArrow }
                    if editing { save } else { pencil }
                } else {
                    menu(accent)
                }
            }
            .besideTitle(Self.titleSize)
        }
    }

    @ViewBuilder private var mark: some View {
        if todo == nil {
            Circle().fill(accent).frame(width: 12, height: 12).frame(width: 22)
        } else {
            TitleCheckbox(done: done) { todoStore.check(opened.event) }
        }
    }

    private var save: some View {
        ReadyButton(title: opened.new ? "Create" : "Save", ready: changed, tone: tone) { finish() }
    }

    private var heightArrow: some View {
        Button { tall.toggle() } label: {
            Image(systemName: "chevron.down")
                .font(.symbol(13, weight: .bold))
                .foregroundStyle(Color.muted)
                .rotationEffect(.degrees(tall ? 0 : 180))
                .frame(width: 34, height: 34)
                .background(Color.chipFill, in: .circle)
                .contentShape(.rect.inset(by: -5))
        }
        .buttonStyle(PressStyle())
        .geometryGroup()
        .accessibilityLabel(tall ? "Shorter card" : "Taller card")
    }

    private func menu(_ ink: Color, fill: Color? = nil) -> EventMenu {
        EventMenu(event: opened.event, times: times.wrappedValue, ink: ink, fill: fill, duplicate: duplicate)
    }

    private var pencil: some View {
        Button { withAnimation(.change) { editing = true; open = nil } } label: {
            Image(systemName: "pencil")
                .pill(accent)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(todo == nil ? "Edit event" : "Edit to-do")
    }

    @ViewBuilder private var rows: some View {
        if let steps = Binding($todoForm)?.steps {
            StepRows(steps: steps, next: $nextStep, open: $stepsOpen, editable: editable, accent: accent, focus: $focus, edit: edit)
        }
        TimeRow(times: times, zones: (form.zone, form.endZone), open: open, editable: editable, accent: accent, toggle: toggle)
        todoRows
        CalendarRow(form: $form, entry: entry, open: open, editable: editable, new: opened.new, accent: accent, toggle: toggle)
            .geometryGroup()
        guestRow.geometryGroup()
        PlaceRow(form: $form, query: $placeQuery, meetLink: opened.event.videoLink, call: opened.event.callLink, open: open, owned: owned, editable: editable, accent: accent, ink: tone.ink, focus: $focus, toggle: toggle, edit: edit)
            .geometryGroup()
        if editable {
            CallRow(form: $form, typed: $typedCall, meetLink: opened.event.videoLink, outlook: eventStore.isOutlook(form.calendar), accent: accent, focus: $focus, keepTyping: keepTyping)
                .geometryGroup()
        }
        NoteRow(notes: $form.notes, owned: owned, editable: editable, accent: tone.ink, focus: $focus, edit: edit)
        ForEach(opened.event.files, id: \.fileUrl) { FileRow(file: $0) }
        if !owned, !form.reminders.isEmpty {
            Line(symbol: "bell") { RowText(form.alertText) }
        }
    }

    @ViewBuilder private var todoRows: some View {
        if let todo, let form = Binding($todoForm) {
            let category = todoStore.category(of: todo, in: form.wrappedValue.list)
            if dueElsewhere {
                DueRow(due: form.due, open: open == .due, editable: editable, accent: accent, prefix: "Due ") { toggle(.due) }
            }
            CategoryRow(list: form.list, category: category, options: categories(for: todo), open: open == .category, editable: editable, accent: accent) { toggle(.category) }
        }
    }

    private func categories(for todo: Todo) -> [Category] { todoStore.lists.map { todoStore.category(of: todo, in: $0.id) } }

    private var dueElsewhere: Bool {
        guard let due = initialTodo?.due, !opened.event.inSeries else { return false }
        let start = opened.times.start
        return !due.matches(start, timed: !opened.times.allDay)
    }

    @ViewBuilder private var guestRow: some View {
        let editable = editable && !form.onPhone
        if editable || !form.guests.isEmpty {
            GuestSearch(guests: $form.guests, query: $guestQuery, rights: organizing ? $form.rights : nil, outlook: eventStore.isOutlook(form.calendar), attendees: opened.event.attendees ?? [], accent: accent, editable: editable, expanded: open == .guests, room: guestRoom, focus: $focus) { toggle(.guests) }
        } else if owned, !form.onPhone {
            AddRow(symbol: "person.2", prompt: "Add people") { edit { toggle(.guests) } }
        }
    }

    private var blocks: Bool {
        opened.new && form.guests.isEmpty && !times.wrappedValue.allDay && entry?.blocksTime == true && !eventStore.isOutlook(form.calendar)
    }

    private var organizing: Bool { opened.new || opened.event.organizer == nil || opened.event.organizer?.me == true }

    private func followKeyboard(_ note: Notification) {
        guard !waiting, !finished || reduceMotion && !tall, let height = note.keyboardHeight else { return }
        let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        let tallest = keyboardCame ? max(keyboard, height) : height
        if height > 0 {
            keyboardCame = true
            Keyboard.remember(height)
        }
        withAnimation(duration > 0 ? .keyboard : nil) { keyboard = height > 0 ? tallest : 0 }
    }

    private func useSentence() -> Bool {
        withAnimation(.change) { typed.use(in: &form) }
    }

    private func dropKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        focus = nil
    }

    private func keepTyping() {
        if keyboard > 0, focus != .title, focus != .notes, focus != .reply { focus = .title }
    }

    private func edit(_ change: () -> Void) {
        withAnimation(.change) { editing = true }
        change()
    }

    private func toggle(_ panel: Panel) {
        guard editable || panel == .guests else { return }
        let next: Panel? = open == panel ? nil : panel
        if focus == .guests {
            Task {
                try? await Task.sleep(for: Self.panelSettle)
                if open != .guests, focus == .guests { focus = .title }
            }
        } else {
            keepTyping()
        }
        if next == .place { placeQuery = MeetingLink.remove(from: form.location) }
        if next == .repeats { customRepeat = form.repeats.isCustom(ends: form.ends) }
        choicesHeight = 0
        withAnimation(.change) { open = next }
    }

    private func back(from page: Panel) {
        guard page == .repeats, customRepeat else { return toggle(page) }
        keepTyping()
        withAnimation(.change) { customRepeat = false }
    }

    private func leave() {
        guard !waiting else { return }
        guard opened.new else {
            guestQuery = ""
            return close(save: true)
        }
        let form = finishedForm
        guard form.guests.isEmpty else {
            return popups.ask(PopupQuestion(title: "Create this event?", choices: [
                PopupChoice(title: "Create") { close(save: true) },
                PopupChoice(title: "Discard", destructive: true) { close(save: false) },
            ], cancel: "Keep editing"))
        }
        close(save: !form.title.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func finish() {
        guard opened.new else { return close(save: true) }
        Task {
            await typed.read(typed.ask(form.title, at: times.wrappedValue, in: form.zone), waiting: false)
            typed.fill(&form, &times.wrappedValue)
            close(save: true)
        }
    }

    private func close(save: Bool) {
        guard !finished else { return }
        guard save && editable && changed else {
            let draft = draft
            closing = times.wrappedValue
            withAnimation(.fade) { eventStore.sketch = nil }
            return dismiss {
                eventStore.opened = nil
                if let draft { eventStore.discard("Event discarded") { (eventStore.sketch, eventStore.opened) = (draft.times, draft) } }
            }
        }
        if opened.new || todo != nil, form.title.trimmingCharacters(in: .whitespaces).isEmpty {
            titleHint = "Add a title first"
            focus = .title
            return
        }
        if let typedLink { EventForm.rememberCall(typedLink) }
        let saved = finishedTodo
        guard opened.new || eventChanged else {
            saveTodo(saved)
            eventStore.sketch = nil
            return dismiss()
        }
        var edit = finishedForm.edit(from: initial, rules: rules, times: times.wrappedValue, initialTimes: opened.times, new: opened.new)
        closing = times.wrappedValue
        if let original = todoStore.todo(opened.copied?.todo) { edit.block(todoStore.duplicate(original, titled: edit.title, planned: false)) }
        guard opened.new else {
            return eventStore.change(opened.event, edit) { version in
                if version != nil { saveTodo(saved, undoable: true) }
                landed(version)
            }
        }
        eventStore.create(opened.event, edit)
        dismiss()
    }

    private var draft: EventStore.Opened? {
        guard opened.new, !form.title.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return EventStore.Opened(event: opened.event, times: times.wrappedValue, new: true, copied: opened.copied, typed: form, reveals: true)
    }

    private func saveTodo(_ saved: TodoForm?, undoable: Bool = false) {
        guard let todo = todoStore.todo(self.todo?.id), let initialTodo, let saved, saved != initialTodo else { return }
        let steps = todoStore.steps(of: todo).map { TodoForm.Step(id: $0.id, title: $0.title) }, kept = Set(saved.steps.map(\.id))
        var changes = saved.todo(from: todo, initial: initialTodo)
        if changedOnce(saved, of: todo) { (changes.title, changes.notes) = (todo.title, todo.notes) }
        todoStore.change(todo, to: changes, steps: saved.steps, planned: false)
        guard undoable else { return }
        let others = eventStore.undoing
        eventStore.undoing = {
            others?()
            todoStore.change(changes, to: todo, steps: steps.map { kept.contains($0.id) ? $0 : TodoForm.Step(title: $0.title) }, planned: false)
        }
    }

    private func changedOnce(_ saved: TodoForm, of todo: Todo) -> Bool {
        guard let id = opened.event.recurringEventId, let series = eventStore.loaded.events.first(where: { $0.id == id }) else { return false }
        return series.summary != saved.title.trimmingCharacters(in: .whitespaces) || saved.notes != initialTodo?.notes && series.notes(of: todo) != saved.notes
    }

    private func delete() {
        guard let todo else { return eventStore.delete(opened.event, done: landed) }
        popups.ask(PopupQuestion(title: "Remove this to-do?", choices: [
            PopupChoice(title: "Take off the calendar") { eventStore.delete(opened.event, done: landed) },
            PopupChoice(title: "Delete the to-do", destructive: true) {
                todoStore.delete(todo)
                eventStore.sketch = nil
                dismiss()
            },
        ]))
    }

    private func duplicate() {
        eventStore.sketch = nil
        dismiss { eventStore.duplicate(opened.event, at: opened.times) }
    }

    private func landed(_ version: Int?) {
        guard version != nil else { return }
        eventStore.sketch = nil
        dismiss()
    }

    private func dismiss(then next: @escaping () -> Void = { eventStore.opened = nil }) {
        let across = pull.offset.width < 0 ? space.width + 40 + pull.offset.width : away
        let motion: Animation = pull.speed > 0 ? .release(pull.speed, over: across) : .follow
        finished = true
        dropKeyboard()
        withAnimation(reduceMotion ? .fade : motion) {
            shown = false
            if pull.offset.width < 0 { pull.offset.width = -space.width - 40 }
        } completion: {
            if finished, eventStore.opened?.id == opened.id { next() }
        }
    }

    private func reopen() {
        todo = Self.todo(of: opened)
        let fresh = Self.form(for: opened, rules: rules, todo: todo), freshTodo = todo.map { Self.form(for: $0, titled: fresh.title) }
        (initial, form) = (fresh, fresh)
        (initialTodo, todoForm, nextStep) = (freshTodo, freshTodo, TodoForm.Step(title: ""))
        (editing, customRepeat, finished) = (opened.new, false, false)
        (guestQuery, placeQuery, typedCall) = ("", "", "")
        open = nil
        withAnimation(reduceMotion ? .fade : .follow) {
            shown = true
            pull.reset()
            if !opened.new { keyboard = 0 }
        }
    }
}
