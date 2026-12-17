import Moneta
import SwiftUI

struct EventEditor: View {
    enum Page: Hashable {
        case time, date, calendar, repeats, reminders, custom, meet, more, guests, place, notes

        var typing: Bool { self == .guests || self == .place || self == .notes }
    }

    enum Field: Hashable { case title, guests, place, notes, reminder }

    static let push = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.38)
    static let rise = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.45)
    static let column: CGFloat = 20
    static let gap: CGFloat = 12
    private static let indent = column + gap
    private static let panelHeight: CGFloat = 336
    private static let side: CGFloat = 8
    private static let floor: CGFloat = 10
    private static let morning = 9

    let opened: EventStore.Opened
    private let initial: EventForm
    private let initialTimes: EventStore.Sketch
    private let rules: [String]
    @State private var form: EventForm
    @State private var page: Page?
    @State private var tall = false
    @State private var shown = false
    @State private var lift: CGFloat = 0
    @State private var swipe: CGFloat = 0
    @State private var space = CGSize.zero
    @State private var contentHeight: CGFloat = 0
    @State private var titleHint = "New event"
    @State private var refocus: Field?
    @State private var finished = false
    @State private var confirmingDelete = false
    @State private var editingEnd = false
    @State private var month = Date.now
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(opened: EventStore.Opened) {
        self.opened = opened
        let event = opened.event
        let times = eventStore.sketch ?? EventStore.Sketch(start: .now, end: .now, allDay: false, tone: eventStore.homeTone)
        let rules = eventStore.rules(of: event)
        let form = EventForm(event, rules: rules, start: times.start, defaults: eventStore.calendar(of: event)?.defaultReminders ?? [])
        self.rules = rules
        initial = form
        initialTimes = times
        _form = State(initialValue: form)
        _month = State(initialValue: times.start)
    }

    private var editable: Bool { opened.new || eventStore.editable(opened.event) }
    private var pushed: Bool { !tall && page != nil }
    private var panelOpen: Bool { tall && page.map { !$0.typing } == true }
    private var keyboardUp: Bool { focus != nil }

    private var times: Binding<EventStore.Sketch> {
        Binding { eventStore.sketch ?? initialTimes } set: { new in
            if eventStore.sketch != nil { eventStore.sketch = new }
        }
    }

    private var toneHex: String? {
        EventForm.colors.first { $0.id == form.color }.map { String(format: "#%06X", $0.hex) } ?? entry?.backgroundColor
    }

    private var tint: Color { Tone(hex: toneHex).faint }

    var body: some View {
        ZStack(alignment: .bottom) {
            Dim(shown: shown, hole: opened.new) { close(save: !opened.new) }
            VStack(spacing: Self.side) {
                card
                if let page, panelOpen { panel(page) }
            }
            .padding(.bottom, keyboardUp || panelOpen ? 0 : Self.floor)
            .offset(y: shown || reduceMotion ? 0 : space.height + 60)
            .opacity(shown || !reduceMotion ? 1 : 0)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .onGeometryChange(for: CGSize.self, of: \.size) { space = $0 }
        .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.4), value: keyboardUp)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.25) : Self.rise) { shown = true }
            if opened.new { focus = .title }
        }
        .onDisappear { eventStore.cardTop = nil }
        .onChange(of: form.title) { _, title in eventStore.sketch?.title = title }
        .onChange(of: toneHex) { _, hex in eventStore.sketch?.tone = Tone(hex: hex) }
        .sensoryFeedback(.selection, trigger: page)
        .confirmationDialog("Delete event?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Event", role: .destructive) { remove() }
        }
        .environment(\.colorScheme, .light)
        .hotReload()
    }

    private var room: CGFloat {
        let bottom = keyboardUp || panelOpen ? 0 : Self.floor
        let below = panelOpen ? Self.panelHeight + Self.side : 0
        return max(160, space.height - bottom - below - Self.side - 23 - 14)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            grabber
            ScrollView {
                ZStack(alignment: .topLeading) {
                    if pushed, let page {
                        pageView(page)
                            .offset(x: swipe)
                            .opacity(1 - min(0.6, swipe / 300))
                            .transition(.asymmetric(insertion: reduceMotion ? .opacity : .offset(x: 56).combined(with: .opacity),
                                                    removal: .opacity.animation(.easeOut(duration: 0.12))))
                    } else {
                        eventView
                            .transition(.asymmetric(insertion: reduceMotion ? .opacity : .offset(x: -56).combined(with: .opacity),
                                                    removal: .opacity.animation(.easeOut(duration: 0.12))))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                    var first = Transaction()
                    first.disablesAnimations = contentHeight == 0
                    withTransaction(first) { contentHeight = height }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .frame(height: min(contentHeight, room))
        }
        .frame(maxWidth: .infinity)
        .background(.white, in: .rect(cornerRadius: 30, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 20, y: 12)
        .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1)
        .padding(.horizontal, Self.side)
        .offset(y: lift)
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minY }) { eventStore.cardTop = $0 }
        .animation(Self.push, value: contentHeight)
        .simultaneousGesture(pushed ? swipeBack : nil)
    }

    private var grabber: some View {
        Capsule()
            .fill(Color(0xD1D1D6))
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .contentShape(.rect)
            .gesture(cardDrag)
            .accessibilityElement()
            .accessibilityLabel(tall ? "Collapse" : "Expand")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { withAnimation(Self.rise) { tall.toggle() } }
    }

    private var cardDrag: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                let dy = value.translation.height
                lift = dy < 0 ? dy * 0.25 : tall ? dy * 0.4 : dy
            }
            .onEnded { value in
                let dy = value.translation.height
                if !tall && dy > 90 { return close(save: !opened.new) }
                withAnimation(Self.rise) {
                    lift = 0
                    if dy < -40 && !tall {
                        tall = true
                    } else if tall && dy > 40 {
                        if keyboardUp { focus = nil } else { tall = false; if page?.typing == true { page = nil } }
                    }
                }
            }
    }

    private var swipeBack: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) || swipe > 0 else { return }
                swipe = max(0, value.translation.width)
            }
            .onEnded { _ in
                if swipe > 70 {
                    withAnimation(.easeOut(duration: 0.22)) { swipe = 400 } completion: {
                        swipe = 0
                        back()
                    }
                } else {
                    withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.3)) { swipe = 0 }
                }
            }
    }

    private var eventView: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                titleRow
                timeRow.padding(.top, 8).padding(.leading, Self.indent)
                dateLine.padding(.top, 3).padding(.leading, Self.indent)
            }
            .contentShape(.rect)
            .simultaneousGesture(cardDrag)
            VStack(alignment: .leading, spacing: 0) { rows }
                .padding(.top, 4)
                .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
                .padding(.top, 8)
            if editable && !tall { tray.padding(.top, 10) }
        }
        .onAppear {
            guard let refocus else { return }
            focus = refocus
            self.refocus = nil
        }
    }

    private var titleRow: some View {
        HStack(spacing: Self.gap) {
            Circle().fill(tint).frame(width: 12, height: 12).frame(width: Self.column)
            Group {
                if editable {
                    TextField("", text: $form.title, prompt: Text(titleHint).foregroundStyle(Color.hint))
                        .focused($focus, equals: .title)
                        .submitLabel(.done)
                        .onSubmit { focus = nil }
                } else {
                    Text(form.title.isEmpty ? "(No title)" : form.title)
                        .lineLimit(2)
                        .strikethrough(opened.event.declined)
                }
            }
            .font(.allo(24, weight: 720))
            .tracking(-0.36)
            .foregroundStyle(Color.cardInk)
            .tint(Color.violet)
            .frame(minHeight: 34)
            if editable {
                Button(opened.new ? "Create" : "Save") { close(save: true) }
                    .font(.allo(15, weight: 650))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(Color.violet, in: .capsule)
                    .buttonStyle(PressStyle())
            }
        }
    }

    private var timeRow: some View {
        HStack(spacing: 8) {
            if times.wrappedValue.allDay {
                timeButton("All day", on: page == .date) { open(.date) }
            } else {
                timeButton(EventForm.clock(times.wrappedValue.start), on: page == .time && !editingEnd) { editingEnd = false; open(.time, toggle: false) }
                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.arrow)
                    .accessibilityHidden(true)
                timeButton(EventForm.clock(times.wrappedValue.end), on: page == .time && editingEnd) { editingEnd = true; open(.time, toggle: false) }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func timeButton(_ text: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.allo(19, weight: 540, digits: true))
                .tracking(-0.19)
                .foregroundStyle(on ? Color.violet : Color.timeInk)
                .overlay(alignment: .bottom) { if on { Capsule().fill(Color.violet).frame(height: 2).offset(y: 5) } }
        }
        .buttonStyle(PressStyle())
        .disabled(!editable)
    }

    private var dateLine: some View {
        let sketch = times.wrappedValue
        let last = Calendar.current.date(byAdding: .day, value: -1, to: sketch.end)!
        let text = sketch.allDay
            ? EventForm.day(sketch.start) + (Calendar.current.isDate(sketch.start, inSameDayAs: last) ? "" : " → " + EventForm.day(last))
            : EventForm.day(sketch.start) + " · " + EventForm.length(sketch.start, sketch.end)
        return HStack(spacing: 10) {
            Button { open(.date) } label: {
                Text(text)
                    .font(.allo(14, weight: 500))
                    .foregroundStyle(page == .date ? Color.violet : Color.soft)
            }
            .buttonStyle(PressStyle())
            .disabled(!editable)
            if editable {
                Button { allDay(!sketch.allDay) } label: {
                    Text(sketch.allDay ? "Set times" : "All day")
                        .font(.allo(13, weight: 650))
                        .foregroundStyle(Color.violet)
                }
                .buttonStyle(PressStyle())
            }
        }
        .frame(minHeight: 20)
    }

    @ViewBuilder private var rows: some View {
        let all = tall
        row(.calendar) {
            Circle().fill(Tone(hex: entry?.backgroundColor).faint).frame(width: 10, height: 10)
        } content: {
            Text(entry?.name ?? "Calendar")
        }
        if form.repeats != .never || all {
            row(.repeats, symbol: "repeat") {
                value(form.repeats == .never ? nil : form.repeatText(form.repeats, start: times.wrappedValue.start), placeholder: "Does not repeat")
            }
        }
        if tall && page == .guests {
            GuestSearch(guests: $form.guests, limit: 8, filled: false, focus: $focus) { done() }
        } else if !form.guests.isEmpty || all {
            row(.guests, symbol: "person.2") {
                if form.guests.isEmpty { value(nil, placeholder: "Add guests") } else { GuestSearch.tags(form.guests) { form.guests.remove(at: $0) } }
            }
        }
        if tall && page == .place {
            PlaceSearch(location: $form.location, limit: 8, filled: false, focus: $focus) { done() }
        } else if !form.location.isEmpty || all {
            row(.place, symbol: "mappin") { value(form.location.isEmpty ? nil : form.location, placeholder: "Add location") }
        }
        if form.meet || all { meetRow }
        if !form.reminders.isEmpty || all {
            row(.reminders, symbol: "bell") {
                value(form.reminders.isEmpty ? nil : form.reminders.map(EventForm.reminderText).joined(separator: " · "), placeholder: "No reminders")
            }
        }
        if all && editable {
            HStack(alignment: .firstTextBaseline, spacing: Self.gap) {
                icon("text.alignleft").frame(height: 20).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                TextField("", text: $form.notes, prompt: Text("Add a note").foregroundStyle(Color.hint), axis: .vertical)
                    .font(.allo(15, weight: 550))
                    .foregroundStyle(Color.cardInk)
                    .tint(Color.violet)
                    .focused($focus, equals: .notes)
                    .lineLimit(1...8)
            }
            .padding(.vertical, 9)
            .frame(minHeight: 38)
            .background(focus == .notes ? Color.violetRow : .clear, in: .rect(cornerRadius: 12))
        } else if !form.notes.isEmpty {
            row(.notes, symbol: "text.alignleft") { Text(form.notes).lineLimit(3) }
        }
        if all {
            row(.more, symbol: "ellipsis") {
                Text([form.busy ? "Busy" : "Free", (EventForm.visibilities.first { $0.0 == form.visibility }?.1 ?? "Default") + " visibility",
                      TimeZone.current.localizedName(for: .generic, locale: .current) ?? ""].joined(separator: " · "))
                    .foregroundStyle(Color.soft)
            }
        } else if !form.moreText.isEmpty {
            row(.more, symbol: "ellipsis") {
                HStack(spacing: 6) {
                    if let color = form.colorTint { Circle().fill(color).frame(width: 10, height: 10) }
                    Text(form.moreText)
                }
            }
        }
    }

    @ViewBuilder private var meetRow: some View {
        if let link = opened.event.videoLink.flatMap(URL.init(string:)), form.meet {
            HStack(spacing: Self.gap) {
                icon("video")
                Link(link.host() ?? "Join video call", destination: link)
                    .font(.allo(15, weight: 500))
                    .foregroundStyle(Color.deepViolet)
                Spacer(minLength: 0)
                if editable {
                    Button { open(.meet) } label: { Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.rowIcon).frame(width: 34, height: 34) }
                        .accessibilityLabel("Video call options")
                }
            }
            .frame(minHeight: 38)
        } else {
            row(.meet, symbol: "video") {
                if form.meet { Text("Google Meet").foregroundStyle(Color.deepViolet) } else { value(nil, placeholder: "Add Google Meet") }
            }
        }
    }

    private var entry: CalendarListEntry? { eventStore.loaded.calendars.first { $0.id == form.calendar } }

    private func value(_ text: String?, placeholder: String) -> some View {
        Text(text ?? placeholder).foregroundStyle(text == nil ? Color.soft : Color.cardInk)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: symbol == "ellipsis" ? 15 : 14, weight: .bold))
            .foregroundStyle(Color.rowIcon)
            .frame(width: Self.column, height: 20)
            .accessibilityHidden(true)
    }

    private func row(_ target: Page, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        row(target) { icon(symbol) } content: { content() }
    }

    private func row(_ target: Page, @ViewBuilder mark: () -> some View, @ViewBuilder content: () -> some View) -> some View {
        Button { open(target) } label: {
            HStack(spacing: Self.gap) {
                mark().frame(width: Self.column, height: 20)
                content()
                    .font(.allo(15, weight: 500))
                    .foregroundStyle(Color.cardInk)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
            .frame(minHeight: 38)
            .background(page == target ? Color.violetRow : .clear, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .disabled(!editable)
    }

    private var tray: some View {
        let sketch = times.wrappedValue
        let items: [(Page?, String, String, Bool)] = [
            (.repeats, "repeat", "Repeat", form.repeats != .never),
            (nil, "sun.max", "All day", false),
            (.guests, "person.2", "Guests", !form.guests.isEmpty),
            (.place, "mappin", "Location", !form.location.isEmpty),
            (.meet, "video", "Google Meet", form.meet),
            (.reminders, "bell", "Reminders", !form.reminders.isEmpty),
            (.notes, "text.alignleft", "Note", !form.notes.isEmpty),
            (.more, "ellipsis", "More", false),
        ]
        let shown = items.filter { !$0.3 }
        return HStack(spacing: max(0, min(8, (space.width - 2 * Self.side - 28 - CGFloat(shown.count) * 40) / CGFloat(max(1, shown.count - 1))))) {
            ForEach(shown, id: \.1) { target, symbol, label, _ in
                let on = target == nil ? sketch.allDay : page == target
                Button {
                    if let target { open(target) } else { allDay(!sketch.allDay) }
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: symbol == "ellipsis" ? 16 : 15, weight: .bold))
                        .foregroundStyle(on ? .white : Color.cardInk)
                        .frame(width: 40, height: 40)
                        .background(on ? Color.violet : Color.button, in: .circle)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func pageView(_ page: Page) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if page.typing {
                header(page) { Text(page == .guests ? "Guests" : page == .place ? "Location" : "Note") }
                switch page {
                case .guests: GuestSearch(guests: $form.guests, limit: 4, filled: true, focus: $focus) { back() }
                case .place: PlaceSearch(location: $form.location, limit: 4, filled: true, focus: $focus) { back() }
                default: noteBox
                }
            } else {
                picker(page, chrome: .pushed)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 2)
    }

    private func header(_ page: Page, @ViewBuilder title: () -> some View) -> some View {
        HStack(spacing: 10) {
            Button { back() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .bold))
                    Text(backTitle(page)).lineLimit(1)
                }
                .font(.allo(15, weight: 650))
                .foregroundStyle(Color.violet)
                .padding(.leading, 10)
                .padding(.trailing, 12)
                .frame(height: 34)
                .background(Color.violetWash, in: .capsule)
            }
            .buttonStyle(PressStyle())
            .frame(maxWidth: (space.width - 44) * 0.55, alignment: .leading)
            Spacer(minLength: 0)
            title().font(.allo(15, weight: 700)).foregroundStyle(Color.cardInk)
        }
        .frame(minHeight: 34)
        .padding(.top, 2)
        .padding(.bottom, 12)
    }

    private func backTitle(_ page: Page) -> String {
        if page == .custom { return "Reminders" }
        let title = form.title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? (opened.new ? "New event" : "Event") : title
    }

    private var noteBox: some View {
        TextField("", text: $form.notes, prompt: Text("Add a note, a link or an agenda").foregroundStyle(Color.hint), axis: .vertical)
            .font(.allo(16, weight: 500))
            .lineSpacing(4)
            .foregroundStyle(Color.cardInk)
            .tint(Color.violet)
            .focused($focus, equals: .notes)
            .lineLimit(5...12)
            .padding(14)
            .frame(minHeight: 150, alignment: .topLeading)
            .background(Color.field, in: .rect(cornerRadius: 18, style: .continuous))
            .onAppear { focus = .notes }
    }

    private func picker(_ page: Page, chrome: EditorPicker.Chrome) -> some View {
        EditorPicker(page: page, chrome: chrome, form: $form, times: times, editingEnd: $editingEnd, month: $month,
                     focus: $focus, existing: !opened.new && editable, back: backTitle(page),
                     go: { next in
                         if let next { withAnimation(Self.push) { self.page = next } } else { back() }
                     },
                     done: { done() }, delete: { confirmingDelete = true })
    }

    private func panel(_ page: Page) -> some View {
        picker(page, chrome: .panel)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .frame(maxWidth: .infinity, alignment: .top)
            .frame(height: Self.panelHeight, alignment: .top)
            .background(Color.field, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
            .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 6)))
    }

    private func open(_ next: Page, toggle: Bool = true) {
        guard editable else { return }
        if tall && next == .notes {
            focus = .notes
            return
        }
        if next == .date { month = times.wrappedValue.start }
        if !next.typing { focus = nil }
        withAnimation(tall ? .easeOut(duration: 0.2) : Self.push) {
            page = toggle && page == next && tall ? nil : next
        }
        if tall && page == nil { focus = .title }
    }

    private func back() {
        if page == .custom { return withAnimation(Self.push) { page = .reminders } }
        refocus = editable ? .title : nil
        withAnimation(Self.push) { page = nil }
    }

    private func done() {
        if pushed { return back() }
        withAnimation(.easeOut(duration: 0.2)) { page = nil }
        if editable { focus = .title }
    }

    private func allDay(_ on: Bool) {
        let day = Calendar.current
        var sketch = times.wrappedValue
        if on {
            sketch.start = day.startOfDay(for: sketch.start)
            sketch.end = max(day.date(byAdding: .day, value: 1, to: day.startOfDay(for: sketch.end - 1))!, day.date(byAdding: .day, value: 1, to: sketch.start)!)
        } else {
            sketch.start = day.date(bySettingHour: Self.morning, minute: 0, second: 0, of: sketch.start)!
            sketch.end = sketch.start + 3600
        }
        sketch.allDay = on
        withAnimation(Self.push) {
            times.wrappedValue = sketch
            if page == .time || page == .date { page = nil }
        }
    }

    private func close(save: Bool) {
        guard !finished else { return }
        if save && opened.new && form.title.trimmingCharacters(in: .whitespaces).isEmpty {
            titleHint = "Add a title first"
            focus = .title
            return
        }
        finished = true
        let sketch = times.wrappedValue
        let edit = form.edit(from: initial, rules: rules, times: sketch, initialTimes: initialTimes, new: opened.new)
        focus = nil
        if opened.new {
            if save { eventStore.create(opened.event, edit) } else { withAnimation(.easeOut(duration: 0.3)) { eventStore.sketch = nil } }
        } else {
            let moved = sketch.start != initialTimes.start || sketch.end != initialTimes.end || sketch.allDay != initialTimes.allDay
            if editable && (form != initial || moved) { eventStore.change(opened.event, edit) }
            eventStore.sketch = nil
        }
        withAnimation(reduceMotion ? .easeOut(duration: 0.25) : Self.rise) { shown = false } completion: {
            if eventStore.opened?.id == opened.id { eventStore.opened = nil }
        }
    }

    private func remove() {
        eventStore.change(opened.event, nil) { landed in
            guard landed != nil else { return }
            finished = true
            focus = nil
            eventStore.sketch = nil
            withAnimation(Self.rise) { shown = false } completion: { eventStore.opened = nil }
        }
    }
}

private struct Dim: View {
    let shown: Bool
    let hole: Bool
    let tap: () -> Void
    @State private var origin = CGPoint.zero

    var body: some View {
        Color.black.opacity(0.14)
            .opacity(shown ? 1 : 0)
            .ignoresSafeArea()
            .onGeometryChange(for: CGPoint.self, of: { $0.frame(in: .global).origin }) { origin = $0 }
            .contentShape(Cutout(hole: hole ? eventStore.sketchFrame.map { $0.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -4, dy: -22) } : nil), eoFill: true)
            .onTapGesture(perform: tap)
            .accessibilityLabel("Close editor")
            .accessibilityAddTraits(.isButton)
            .hotReload()
    }
}

private struct Cutout: Shape {
    let hole: CGRect?

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -200, dy: -200))
        if let hole { path.addRect(hole) }
        return path
    }
}

extension View {
    func scopeQuestion(shown: Bool) -> some View {
        let deleting = eventStore.asking?.edit == nil
        return alert(
            deleting ? "Delete a repeating event" : "Change a repeating event",
            isPresented: Binding { shown && eventStore.asking != nil } set: { if !$0 { eventStore.answer(nil) } }
        ) {
            let role: ButtonRole? = deleting ? .destructive : nil
            if eventStore.asking?.allowsThisEvent != false {
                Button("This event", role: role) { eventStore.answer(.this) }
            }
            Button("This and following events", role: role) { eventStore.answer(.following) }
            Button("All events", role: role) { eventStore.answer(.all) }
            Button("Cancel", role: .cancel) { eventStore.answer(nil) }
        }
    }
}
