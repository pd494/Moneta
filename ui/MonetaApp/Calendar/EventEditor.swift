import Moneta
import SwiftUI

struct EventEditor: View {
    enum Panel: Hashable {
        case time, calendar, reminders, custom, guests, place, repeats, notes, more

        var typing: Bool { self == .guests || self == .place || self == .notes }
    }

    enum Field: Hashable { case title, guests, place, notes, reminder }

    private enum Pull { case lift, slide, none }

    static let rise = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.45)
    static let unfold = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.22)
    private static let settle = Animation.spring(duration: 0.35)
    private static let unfolding = AnyTransition.modifier(active: Unfold(progress: 0), identity: Unfold(progress: 1))
    private static let side: CGFloat = 8
    private static let indent: CGFloat = 42
    private static let headIndent: CGFloat = 22
    private static let morning = 9

    let opened: EventStore.Opened
    private let initial: EventForm
    private let initialTimes: EventStore.Sketch
    private let rules: [String]
    @State private var form: EventForm
    @State private var open: Panel?
    @State private var shown = false
    @State private var drag = CGSize.zero
    @State private var pull: Pull?
    @State private var space = CGSize.zero
    @State private var headerBottom: CGFloat = 0
    @State private var titleHint = "New event"
    @State private var finished = false
    @State private var confirmingDelete = false
    @State private var editingEnd = false
    @State private var week = Date.now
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
    }

    private var editable: Bool { opened.new || eventStore.editable(opened.event) }

    private var times: Binding<EventStore.Sketch> {
        Binding { eventStore.sketch ?? initialTimes } set: { new in
            if eventStore.sketch != nil { eventStore.sketch = new }
        }
    }

    private var toneHex: String? {
        EventForm.colors.first { $0.id == form.color }.map { String(format: "#%06X", $0.hex) } ?? entry?.backgroundColor
    }

    private var accent: Color { Tone(hex: toneHex).faint }

    private var entry: CalendarListEntry? { eventStore.loaded.calendars.first { $0.id == form.calendar } }

    var body: some View {
        ZStack {
            Dim(shown: shown, hole: opened.new) { close(save: !opened.new) }
            card
                .padding(.horizontal, Self.side)
                .padding(.bottom, Self.side)
                .offset(x: drag.width, y: drag.height + (shown || reduceMotion || drag.width < 0 ? 0 : space.height + 60))
                .opacity(shown || !reduceMotion ? 1 : 0)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .onGeometryChange(for: CGSize.self, of: \.size) { space = $0 }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.25) : Self.rise) { shown = true }
            if opened.new { focus = .title }
        }
        .onChange(of: form.title) { _, title in eventStore.sketch?.title = title }
        .onChange(of: toneHex) { _, hex in eventStore.sketch?.tone = Tone(hex: hex) }
        .sensoryFeedback(.selection, trigger: open)
        .confirmationDialog("Delete event?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Event", role: .destructive) { remove() }
        }
        .environment(\.colorScheme, .light)
        .hotReload()
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if open == .time {
                            timePanel.transition(Self.unfolding)
                        }
                        rows
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 18)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: open) { _, panel in
                    guard let panel, panel.typing else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        guard open == panel else { return }
                        withAnimation(Self.unfold) { proxy.scrollTo(panel, anchor: .top) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.white, in: .rect(cornerRadius: 30, style: .continuous))
        .clipShape(.rect(cornerRadius: 30, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 22, y: 14)
        .simultaneousGesture(open == .custom ? nil : dismissDrag)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule()
                .fill(Color.grabber)
                .frame(width: 36, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .accessibilityHidden(true)
            titleRow.padding(.top, 8)
            timeLine.padding(.top, 10).padding(.leading, Self.headIndent)
            dateLine.padding(.top, 3).padding(.leading, Self.headIndent)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).maxY }) { headerBottom = $0 }
    }

    private var titleRow: some View {
        HStack(spacing: 10) {
            Circle().fill(accent).frame(width: 12, height: 12)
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
            .font(.allo(22, weight: 650))
            .foregroundStyle(Color.cardInk)
            .tint(accent)
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            if editable {
                Button { close(save: true) } label: {
                    Text(opened.new ? "Create" : "Save")
                        .font(.allo(15, weight: 650))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .background(accent, in: .capsule)
                        .shadow(color: accent.opacity(0.4), radius: 7, y: 4)
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private var timeLine: some View {
        let sketch = times.wrappedValue
        let calendar = Calendar.current
        let last = lastDay(sketch)
        return Button { toggle(.time) } label: {
            HStack(spacing: 8) {
                if sketch.allDay {
                    if calendar.isDate(sketch.start, inSameDayAs: last) {
                        Text("All day")
                    } else {
                        Text(Self.short(sketch.start))
                        arrow
                        Text(Self.short(last))
                    }
                } else {
                    Text(EventForm.clock(sketch.start))
                    arrow
                    Text(EventForm.clock(sketch.end))
                }
            }
            .font(.allo(34, weight: 750, digits: true))
            .tracking(-1.02)
            .foregroundStyle(open == .time ? accent : Color.cardInk)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .buttonStyle(PressStyle())
        .disabled(!editable)
    }

    private var arrow: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(Color(0xB0B0B8))
    }

    private var dateLine: some View {
        let sketch = times.wrappedValue
        let calendar = Calendar.current
        let last = lastDay(sketch)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: sketch.start), to: calendar.startOfDay(for: last)).day! + 1
        let text = sketch.allDay
            ? EventForm.day(sketch.start) + (days > 1 ? " \u{00B7} \(days) days" : "")
            : days > 1 ? EventForm.day(sketch.start) + " \u{2192} " + EventForm.day(last)
            : EventForm.day(sketch.start) + " \u{00B7} " + EventForm.length(sketch.start, sketch.end)
        return HStack(spacing: 8) {
            Text(text)
                .font(.allo(15, weight: 500))
                .foregroundStyle(Color.soft)
                .lineLimit(1)
            if editable {
                Button { allDay(!sketch.allDay) } label: {
                    Text("All day")
                        .font(.allo(13, weight: 650))
                        .foregroundStyle(sketch.allDay ? .white : accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(sketch.allDay ? accent : accent.mix(with: .white, by: 0.9), in: .capsule)
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(sketch.allDay ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var rows: some View {
        row(.calendar, glyph: .calendar, value: entry.map(EventStore.label), placeholder: "Calendar") { calendarPanel }
        row(.reminders, glyph: .bell, value: form.reminders.isEmpty ? nil : form.reminders.map(EventForm.reminderText).joined(separator: ", "),
            placeholder: "No alerts") { reminderPanel }
        row(.guests, glyph: .guests, value: form.guests.isEmpty ? nil : form.guests.map(\.name).joined(separator: ", "), placeholder: "Add people") {
            GuestSearch(guests: $form.guests, accent: accent, focus: $focus)
        }
        row(.place, glyph: .pin, value: form.location.isEmpty ? nil : form.location, placeholder: "Add a place") {
            PlaceSearch(location: $form.location, accent: accent, focus: $focus)
        }
        row(.repeats, glyph: .repeats, value: form.repeats == .never ? nil : form.repeatText(form.repeats, start: times.wrappedValue.start),
            placeholder: "Does not repeat") { repeatPanel }
        meetRow
        row(.notes, glyph: .note, value: form.notes.isEmpty ? nil : form.notes, placeholder: "Add a note") {
            InlineField(text: $form.notes, prompt: "Agenda, link, details", accent: accent, focus: $focus, field: .notes, lines: 4...10)
        }
        if editable {
            row(.more, glyph: .more, value: form.moreText.isEmpty ? nil : form.moreText, placeholder: "More options") { morePanel }
        }
    }

    private func label(_ glyph: Glyph.Kind, value: String?, placeholder: String, open: Bool) -> some View {
        HStack(spacing: 14) {
            Glyph(glyph)
                .scaleEffect(1.15)
                .foregroundStyle(value == nil ? Color.rowOff : Color.cardInk)
                .frame(width: 22, height: 34)
            Text(value ?? placeholder)
                .font(.allo(16, weight: value == nil ? 500 : 650))
                .foregroundStyle(open ? accent : value == nil ? Color.hint : Color.cardInk)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .contentShape(.rect)
    }

    private func row(_ panel: Panel, glyph: Glyph.Kind, value: String?, placeholder: String, @ViewBuilder content: () -> some View) -> some View {
        let isOpen = opens(panel)
        return VStack(alignment: .leading, spacing: 0) {
            Button { toggle(panel) } label: {
                label(glyph, value: value, placeholder: placeholder, open: isOpen)
            }
            .buttonStyle(PressStyle())
            .disabled(!editable)
            if isOpen {
                content()
                    .padding(.leading, Self.indent)
                    .padding(.trailing, 6)
                    .padding(.top, 2)
                    .padding(.bottom, 12)
                    .transition(Self.unfolding)
            }
        }
        .id(panel)
    }

    private var meetRow: some View {
        HStack(spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.2)) { form.meet.toggle() } } label: {
                label(.video, value: form.meet ? "Google Meet" : nil, placeholder: "Add Google Meet", open: false)
            }
            .buttonStyle(PressStyle())
            if form.meet, let link = opened.event.videoLink.flatMap(URL.init(string:)) {
                Link("Join", destination: link)
                    .font(.allo(15, weight: 650))
                    .foregroundStyle(accent)
            }
            Toggle("Google Meet", isOn: $form.meet)
                .labelsHidden()
                .tint(accent)
                .scaleEffect(0.9)
                .padding(.trailing, 2)
        }
        .disabled(!editable)
    }

    private var timePanel: some View {
        let sketch = times.wrappedValue
        let calendar = Calendar.current
        let chosen = editingEnd ? lastDay(sketch) : sketch.start
        let firstDay = calendar.startOfDay(for: sketch.start)
        return VStack(alignment: .leading, spacing: 10) {
            Flow(spacing: 7) {
                Chip("Starts", on: !editingEnd, accent: accent) { side(end: false) }
                Chip("Ends", on: editingEnd, accent: accent) { side(end: true) }
            }
            Flow(spacing: 7) {
                Chip("\u{2039}", accent: accent) { shiftWeek(-7) }
                    .accessibilityLabel("Earlier days")
                ForEach(0..<7, id: \.self) { offset in
                    let day = calendar.date(byAdding: .day, value: offset, to: week)!
                    let early = editingEnd && day < firstDay
                    Chip(day.formatted(.dateTime.weekday(.abbreviated).day()), on: calendar.isDate(day, inSameDayAs: chosen), accent: accent) { pick(day) }
                        .disabled(early)
                        .opacity(early ? 0.35 : 1)
                }
                Chip("\u{203A}", accent: accent) { shiftWeek(7) }
                    .accessibilityLabel("Later days")
            }
            if !sketch.allDay {
                TimeWheel(time: editingEnd ? endTime : startTime, surface: Color.chipFill)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
        .padding(.bottom, 14)
    }

    private var calendarPanel: some View {
        Flow(spacing: 7) {
            ForEach(eventStore.writable, id: \.id) { calendar in
                Chip(EventStore.label(calendar), on: form.calendar == calendar.id, dot: Tone(hex: calendar.backgroundColor).faint, accent: accent) {
                    form.calendar = calendar.id
                    form.color = nil
                }
            }
        }
    }

    @ViewBuilder private var reminderPanel: some View {
        if open == .custom {
            ReminderRuler(reminders: $form.reminders, surface: Color.chipFill, focus: $focus) {
                focus = nil
                withAnimation(Self.unfold) { open = .reminders }
            }
            .transition(.identity)
        } else {
            let custom = form.reminders.filter { !EventForm.quickReminders.contains($0) }
            let full = form.reminders.count >= EventForm.mostReminders
            Flow(spacing: 7) {
                ForEach(EventForm.quickReminders + custom, id: \.self) { minutes in
                    let on = form.reminders.contains(minutes)
                    Chip(EventForm.reminderName(minutes), on: on, accent: accent) { toggleReminder(minutes) }
                        .disabled(full && !on)
                        .opacity(full && !on ? 0.4 : 1)
                }
                Chip("Custom\u{2026}", accent: accent) { withAnimation(Self.unfold) { open = .custom } }
                    .disabled(full)
                    .opacity(full ? 0.4 : 1)
            }
            .transition(.identity)
        }
    }

    private var repeatPanel: some View {
        let options: [EventForm.Repeat] = [.never] + EventForm.presets.map(EventForm.Repeat.preset) + (form.repeats == .custom ? [.custom] : [])
        return Flow(spacing: 7) {
            ForEach(options, id: \.self) { option in
                Chip(form.repeatText(option, start: times.wrappedValue.start), on: form.repeats == option, accent: accent) { form.repeats = option }
            }
        }
    }

    private var morePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Flow(spacing: 7) {
                Chip("Busy", on: form.busy, accent: accent) { form.busy = true }
                Chip("Free", on: !form.busy, accent: accent) { form.busy = false }
            }
            Flow(spacing: 7) {
                ForEach(EventForm.visibilities, id: \.1) { visibility, name in
                    Chip(name, on: form.visibility == visibility, accent: accent) { form.visibility = visibility }
                }
            }
            HStack(spacing: 10) {
                ForEach(EventForm.colors, id: \.id) { color in
                    let on = form.color == color.id
                    Button { form.color = on ? nil : color.id } label: {
                        Circle()
                            .fill(Color(color.hex))
                            .frame(width: 26, height: 26)
                            .padding(3)
                            .overlay { if on { Circle().stroke(Color(color.hex), lineWidth: 2) } }
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Color \(color.id)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .sensoryFeedback(.selection, trigger: form.color)
            if !opened.new {
                Button { confirmingDelete = true } label: {
                    Text("Delete event")
                        .font(.allo(14, weight: 650))
                        .foregroundStyle(Color.nowLine)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.nowLine.opacity(0.08), in: .capsule)
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                let move = value.translation
                if pull == nil {
                    pull = abs(move.width) > abs(move.height) ? .slide : value.startLocation.y < headerBottom ? .lift : Pull.none
                }
                switch pull {
                case .lift: drag.height = move.height < 0 ? move.height * 0.2 : move.height
                case .slide: drag.width = move.width > 0 ? move.width * 0.2 : move.width
                default: break
                }
            }
            .onEnded { value in
                let ended = pull
                pull = nil
                if ended == .lift, value.translation.height > 90 || value.predictedEndTranslation.height > 240 {
                    return close(save: false)
                }
                if ended == .slide, value.translation.width < -100 || value.predictedEndTranslation.width < -260 {
                    withAnimation(.easeOut(duration: 0.22)) { drag.width = -space.width - 40 }
                    return close(save: false)
                }
                withAnimation(Self.settle) { drag = .zero }
            }
    }

    private var startTime: Binding<Date> {
        Binding { times.wrappedValue.start } set: { start in
            var sketch = times.wrappedValue
            let length = sketch.end.timeIntervalSince(sketch.start)
            sketch.start = start
            sketch.end = start + length
            times.wrappedValue = sketch
        }
    }

    private var endTime: Binding<Date> {
        Binding { times.wrappedValue.end } set: { end in
            let start = times.wrappedValue.start
            times.wrappedValue.end = end > start ? end : start + 900
        }
    }

    private static func short(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day())
    }

    private func lastDay(_ sketch: EventStore.Sketch) -> Date {
        sketch.allDay ? Calendar.current.date(byAdding: .day, value: -1, to: sketch.end)! : sketch.end
    }

    private func opens(_ panel: Panel) -> Bool {
        open == panel || (panel == .reminders && open == .custom)
    }

    private func toggle(_ panel: Panel) {
        guard editable else { return }
        let next: Panel? = opens(panel) ? nil : panel
        if next == .time { side(end: false) }
        if next?.typing != true { focus = nil }
        withAnimation(Self.unfold) { open = next }
    }

    private func side(end: Bool) {
        editingEnd = end
        let sketch = times.wrappedValue
        week = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: end ? lastDay(sketch) : sketch.start))!
    }

    private func shiftWeek(_ days: Int) {
        week = Calendar.current.date(byAdding: .day, value: days, to: week)!
    }

    private func pick(_ day: Date) {
        let calendar = Calendar.current
        var sketch = times.wrappedValue
        if editingEnd {
            if sketch.allDay {
                sketch.end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))!
            } else {
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: sketch.end), to: calendar.startOfDay(for: day)).day!
                sketch.end = calendar.date(byAdding: .day, value: days, to: sketch.end)!
                if sketch.end <= sketch.start { sketch.end = sketch.start + 900 }
            }
        } else {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: sketch.start), to: calendar.startOfDay(for: day)).day!
            sketch.start = calendar.date(byAdding: .day, value: days, to: sketch.start)!
            sketch.end = calendar.date(byAdding: .day, value: days, to: sketch.end)!
        }
        times.wrappedValue = sketch
    }

    private func toggleReminder(_ minutes: Int) {
        if let index = form.reminders.firstIndex(of: minutes) {
            form.reminders.remove(at: index)
        } else if form.reminders.count < EventForm.mostReminders {
            form.reminders = (form.reminders + [minutes]).sorted()
        }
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
        withAnimation(Self.unfold) { times.wrappedValue = sketch }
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
            if save { eventStore.create(opened.event, edit) } else { withAnimation(.easeOut(duration: 0.25)) { eventStore.sketch = nil } }
        } else {
            let moved = sketch.start != initialTimes.start || sketch.end != initialTimes.end || sketch.allDay != initialTimes.allDay
            if save && editable && (form != initial || moved) { eventStore.change(opened.event, edit) }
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

private struct Unfold: ViewModifier, @MainActor Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        Fold(progress: progress) { content }.clipped()
    }
}

private struct Fold: Layout {
    let progress: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: size.width, height: size.height * progress)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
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
