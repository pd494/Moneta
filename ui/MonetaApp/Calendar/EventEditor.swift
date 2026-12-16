import Moneta
import SwiftUI

struct EventEditor: View {
    private static let morning = 9
    private static let presets: [RepeatPreset] = [.daily, .weekdays, .weekly, .monthly, .yearly]
    private static let guestsShown = 5
    private static let accepted = Color(0x34C759)
    private static let wheel: CGFloat = 168
    private static let side: CGFloat = 20
    private static let touch: CGFloat = 44
    private static let motion = Animation.spring(duration: 0.32, bounce: 0)
    private static let ordinal = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter
    }()

    private enum Part { case date, start, end }
    private enum Field { case title, location, notes }
    private enum Repeat: Hashable { case never, preset(RepeatPreset), custom }

    private struct Form: Equatable {
        var title: String
        var allDay: Bool
        var start: Date
        var end: Date
        var repeats: Repeat
        var calendar: String
        var location: String
        var notes: String
    }

    let event: Event
    let new: Bool
    private let initial: Form
    private let rules: [String]
    @State private var form: Form
    @State private var part: Part?
    @State private var height: CGFloat = 200
    @State private var tall = false
    @State private var finished = false
    @State private var confirmingDelete = false
    @FocusState private var focus: Field?
    @ScaledMetric private var scale: CGFloat = 1
    @Environment(\.dismiss) private var dismiss

    init(event: Event, new: Bool) {
        self.event = event
        self.new = new
        let drawn = CalendarEvent(event, in: .current)
        let rules = eventStore.rules(of: event)
        let lines = rules.filter { $0.hasPrefix("RRULE:") }
        let preset = Self.presets.first { [$0.rule(starting: drawn.start, in: .current)] == lines }
        let form = Form(
            title: event.summary ?? "", allDay: drawn.allDay, start: drawn.start,
            end: drawn.allDay ? Calendar.current.date(byAdding: .day, value: -1, to: drawn.end)! : drawn.end,
            repeats: lines.isEmpty ? .never : preset.map(Repeat.preset) ?? .custom,
            calendar: event.calendar ?? "", location: event.location ?? "", notes: event.description.map(Self.plain) ?? "")
        self.rules = rules
        initial = form
        _form = State(initialValue: form)
    }

    private var editable: Bool { eventStore.editable(event) }
    private var repeating: Bool { event.recurringEventId != nil }
    private var entry: CalendarListEntry? { eventStore.loaded.calendars.first { $0.id == form.calendar } }
    private var tone: Tone { Tone(hex: entry?.backgroundColor) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                titleField
                hero.padding(.top, 14)
                dateLine.padding(.top, 2)
                if let part { picker(part).transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top))) }
                facts.padding(.top, 8)
                if editable { footer.padding(.top, 20) }
            }
            .padding(.horizontal, Self.side)
            .padding(.top, 28)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .presentationDetents(tall ? [.height(height), .large] : [.height(height)], selection: Binding { tall ? .large : .height(height) } set: { tall = $0 == .large })
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground(.white)
        .scopeQuestion(shown: true)
        .confirmationDialog("Delete event?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Event", role: .destructive) { remove() }
        }
        .onAppear { if new { focus = .title } }
        .onChange(of: focus) { _, field in withAnimation(Self.motion) { tall = field == .notes } }
        .onDisappear { if !finished { save() } }
        .environment(\.colorScheme, .light)
        .hotReload()
    }

    @ViewBuilder private var titleField: some View {
        Group {
            if editable {
                TextField("New event", text: titleText, axis: .vertical)
                    .focused($focus, equals: .title)
                    .submitLabel(.done)
            } else {
                Text(form.title.isEmpty ? "(No title)" : form.title)
                    .textSelection(.enabled)
            }
        }
        .font(.allo(21 * scale, weight: 700))
        .foregroundStyle(Color.cardInk)
        .tint(Color.violet)
        .strikethrough(event.declined)
    }

    private var titleText: Binding<String> {
        Binding {
            form.title
        } set: { typed in
            if typed.hasSuffix("\n"), typed.count == form.title.count + 1 { return dismiss() }
            form.title = typed.replacing(/[\r\n]+/, with: " ")
        }
    }

    private var hero: some View {
        HStack(alignment: .center, spacing: 12) {
            if form.allDay {
                Text("All day")
                    .font(.allo(28 * scale, weight: 650))
                    .foregroundStyle(Color.cardInk)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    clock(.start, form.start)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 14 * scale, weight: .semibold))
                        .foregroundStyle(Color.muted.opacity(0.7))
                        .accessibilityHidden(true)
                    clock(.end, form.end)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            if editable || form.repeats != .never { repeatButton }
        }
    }

    private func clock(_ which: Part, _ date: Date) -> some View {
        let hour = Calendar.current.component(.hour, from: date)
        return tappable(which) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(String(format: "%d:%02d", (hour + 11) % 12 + 1, Calendar.current.component(.minute, from: date)))
                    .font(.allo(28 * scale, weight: 650, digits: true))
                Text(hour < 12 ? Calendar.current.amSymbol.lowercased() : Calendar.current.pmSymbol.lowercased())
                    .font(.allo(13 * scale, weight: 600))
                    .foregroundStyle(Color.muted)
            }
        }
        .accessibilityLabel(which == .start ? "Starts \(date.formatted(date: .omitted, time: .shortened))" : "Ends \(date.formatted(date: .omitted, time: .shortened))")
    }

    private var dateLine: some View {
        HStack(spacing: 6) {
            tappable(.date) { Text(form.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) }
            if !Calendar.current.isDate(form.start, inSameDayAs: form.end) {
                Image(systemName: "arrow.right").font(.system(size: 10 * scale, weight: .semibold)).accessibilityHidden(true)
                tappable(form.allDay ? .end : nil) { Text(form.end.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) }
            }
            if editable {
                Button { allDay(!form.allDay) } label: {
                    Text(form.allDay ? "Set times" : "All day")
                        .font(.allo(12.5 * scale, weight: 600))
                        .foregroundStyle(Color.violet)
                        .padding(.horizontal, 6)
                        .frame(minHeight: Self.touch)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
            }
        }
        .font(.allo(14 * scale, weight: 550))
        .foregroundStyle(Color.muted)
        .frame(minHeight: editable ? Self.touch : 24, alignment: .leading)
    }

    @ViewBuilder private func tappable(_ which: Part?, @ViewBuilder label: () -> some View) -> some View {
        if editable, let which {
            Button {
                focus = nil
                withAnimation(Self.motion) { part = part == which ? nil : which }
            } label: {
                label()
                    .foregroundStyle(part == which ? Color.violet : Color.cardInk)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
        } else {
            label().foregroundStyle(Color.cardInk)
        }
    }

    private func picker(_ which: Part) -> some View {
        let shown: DatePickerComponents = form.allDay || which == .date ? .date : .hourAndMinute
        let selection = switch which {
        case .date, .start: Binding { form.start } set: { moveStart(to: $0) }
        case .end: $form.end
        }
        return DatePicker("", selection: selection, in: (which == .end ? form.start : .distantPast)..., displayedComponents: shown)
            .datePickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity, maxHeight: Self.wheel)
            .clipped()
    }

    private var repeatButton: some View {
        let on = form.repeats != .never
        let label = HStack(spacing: 5) {
            Image(systemName: "arrow.trianglehead.2.clockwise").font(.system(size: 11 * scale, weight: .bold)).accessibilityHidden(true)
            if on { Text(repeatLabel(form.repeats)).lineLimit(1) }
        }
        .font(.allo(12.5 * scale, weight: 600))
        .foregroundStyle(on ? tone.ink : Color.muted)
        .padding(.horizontal, on ? 10 : 0)
        .frame(minWidth: 32, minHeight: 32)
        .background(on ? tone.fill : .clear, in: .capsule)
        .overlay { if !on { Capsule().strokeBorder(Color.gridLine, lineWidth: 1) } }
        .frame(minWidth: Self.touch, minHeight: Self.touch)
        .contentShape(.rect)
        .accessibilityLabel(on ? repeatLabel(form.repeats) : "Repeat")
        return Group {
            if editable { Menu { repeatChoices } label: { label } } else { label }
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 0) {
            line("circle.fill", tint: tone.faint) {
                if editable && !(repeating && form.repeats != initial.repeats) {
                    Menu { calendarChoices } label: {
                        HStack(spacing: 4) {
                            Text(entry?.name ?? "Calendar").lineLimit(1).truncationMode(.middle)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9 * scale, weight: .bold)).foregroundStyle(Color.muted)
                        }
                        .contentShape(.rect)
                    }
                    .foregroundStyle(Color.cardInk)
                } else {
                    Text(entry?.name ?? "").lineLimit(1).truncationMode(.middle)
                }
            }
            if editable || !form.location.isEmpty {
                line("mappin") {
                    if editable {
                        TextField("Add location", text: $form.location, axis: .vertical)
                            .focused($focus, equals: .location)
                    } else {
                        Text(form.location).textSelection(.enabled)
                    }
                }
            }
            if editable || !form.notes.isEmpty {
                line("text.alignleft") {
                    if editable {
                        TextField("Add note", text: $form.notes, axis: .vertical)
                            .focused($focus, equals: .notes)
                            .lineLimit(1...8)
                    } else {
                        Text(form.notes).textSelection(.enabled)
                    }
                }
            }
            details
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if !new {
                Button {
                    if repeating { remove() } else { confirmingDelete = true }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 14 * scale, weight: .semibold))
                        .foregroundStyle(Color.nowLine)
                        .frame(width: 40, height: 40)
                        .background(Color.nowLine.opacity(0.08), in: .circle)
                        .frame(width: Self.touch, height: Self.touch)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Delete event")
            }
            Spacer()
            Button {
                finished = true
                if new { eventStore.discard(event) }
                dismiss()
            } label: {
                Text("Cancel")
                    .foregroundStyle(Color.cardInk.opacity(0.7))
                    .padding(.horizontal, 16)
                    .frame(minHeight: Self.touch)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            Button { dismiss() } label: {
                Text(new ? "Create" : "Save")
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(height: 40)
                    .background(Color.violet, in: .capsule)
                    .frame(minHeight: Self.touch)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .disabled(new && form.title.trimmingCharacters(in: .whitespaces).isEmpty)
            .opacity(new && form.title.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
        }
        .font(.allo(15 * scale, weight: 650))
        .padding(.top, 10)
        .overlay(alignment: .top) { Color.gridLine.frame(height: 1).padding(.horizontal, -Self.side) }
    }

    private var repeatChoices: some View {
        Picker("Repeat", selection: $form.repeats) {
            Text("Does not repeat").tag(Repeat.never)
            ForEach(Self.presets, id: \.self) { preset in
                Text(repeatLabel(.preset(preset))).tag(Repeat.preset(preset))
            }
            if initial.repeats == .custom { Text("Custom").tag(Repeat.custom) }
        }
    }

    private var calendarChoices: some View {
        Picker("Calendar", selection: $form.calendar) {
            ForEach(eventStore.writable, id: \.id) { Text($0.name).tag($0.id) }
        }
    }



    @ViewBuilder private var details: some View {
        if let link = event.videoLink.flatMap(URL.init(string:)) {
            line("video") { Link("Join video call", destination: link).foregroundStyle(Color.violet) }
        }
        if let attendees = event.attendees, !attendees.isEmpty {
            line("person.2") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(attendees.prefix(Self.guestsShown).enumerated()), id: \.offset) { _, attendee in
                        HStack(spacing: 6) {
                            Image(systemName: Self.symbol(attendee.responseStatus))
                                .font(.system(size: 12 * scale))
                                .foregroundStyle(Self.color(attendee.responseStatus))
                                .accessibilityHidden(true)
                            Text(attendee.displayName ?? attendee.email).lineLimit(1).truncationMode(.middle)
                            if attendee.organizer == true { tag("Organizer") }
                            if attendee.optional == true { tag("Optional") }
                        }
                    }
                    if attendees.count > Self.guestsShown {
                        Text("+\(attendees.count - Self.guestsShown) more").foregroundStyle(Color.muted)
                    }
                }
            }
            
        } else if let organizer = event.organizer, !new, organizer.email != event.calendar {
            line("person") { Text("Organized by \(organizer.displayName ?? organizer.email)").lineLimit(1).truncationMode(.middle) }
        }
        if !new, !reminders.isEmpty {
            line("bell") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(reminders.enumerated()), id: \.offset) { Text($0.element) }
                }
            }
            
        }
    }

    private func line(_ symbol: String, tint: Color = .muted, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: (symbol == "circle.fill" ? 9 : 13) * scale, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 18 * scale, height: UIFont.allo(15 * scale, weight: 500).lineHeight)
                .accessibilityHidden(true)
            content()
                .font(.allo(15 * scale, weight: 500))
                .foregroundStyle(Color.cardInk)
                .tint(Color.violet)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 11)
        .contentShape(.rect)
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.allo(11 * scale, weight: 600))
            .foregroundStyle(Color.muted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.cardInk.opacity(0.06), in: .capsule)
            .fixedSize()
    }


    private var edit: EventEdit {
        var edit = EventEdit()
        if new || form.title != initial.title { edit.title = form.title.trimmingCharacters(in: .whitespaces) }
        if form.location != initial.location { edit.location = form.location }
        if form.notes != initial.notes { edit.description = form.notes }
        if new || form.start != initial.start || form.end != initial.end || form.allDay != initial.allDay {
            let day = Calendar.current
            edit.allDay = form.allDay
            edit.start = form.allDay ? day.startOfDay(for: form.start) : form.start
            edit.end = form.allDay ? day.date(byAdding: .day, value: 1, to: day.startOfDay(for: form.end))! : form.end
            if form.allDay || initial.allDay { edit.startZone = .current }
        }
        let lines = switch form.repeats {
        case .never: [String]()
        case .preset(let preset): [preset.rule(starting: form.start, in: .current)] + rules.filter { !$0.hasPrefix("RRULE:") }
        case .custom: rules
        }
        if lines != rules { edit.recurrence = lines }
        if new || form.calendar != initial.calendar { edit.calendar = form.calendar }
        return edit
    }

    private func save() {
        if new {
            guard !form.title.trimmingCharacters(in: .whitespaces).isEmpty else { return eventStore.discard(event) }
            eventStore.create(event, edit)
        } else if editable, form != initial {
            eventStore.change(event, edit)
        }
    }

    private func remove() {
        eventStore.change(event, nil) { landed in
            guard landed != nil else { return }
            finished = true
            dismiss()
        }
    }

    private func allDay(_ on: Bool) {
        let day = Calendar.current
        withAnimation(Self.motion) {
            part = nil
            form.allDay = on
            if on {
                form.start = day.startOfDay(for: form.start)
                form.end = max(day.startOfDay(for: form.end - 1), form.start)
            } else {
                form.start = day.date(bySettingHour: Self.morning, minute: 0, second: 0, of: form.start)!
                form.end = day.date(bySettingHour: Self.morning + 1, minute: 0, second: 0, of: form.end)!
            }
        }
    }

    private func moveStart(to start: Date) {
        let day = Calendar.current
        if form.allDay {
            let days = day.dateComponents([.day], from: day.startOfDay(for: form.start), to: day.startOfDay(for: start)).day!
            form.end = day.date(byAdding: .day, value: days, to: form.end)!
        } else {
            form.end = start + form.end.timeIntervalSince(form.start)
        }
        form.start = start
    }

    private func repeatLabel(_ repeats: Repeat) -> String {
        switch repeats {
        case .never: "Repeat"
        case .custom: "Custom"
        case .preset(.daily): "Every day"
        case .preset(.weekdays): "Weekdays"
        case .preset(.weekly): "Every \(form.start.formatted(.dateTime.weekday(.wide)))"
        case .preset(.monthly):
            "Monthly on the \(Self.ordinal.string(from: Calendar.current.component(.day, from: form.start) as NSNumber)!)"
        case .preset(.yearly): "Every \(form.start.formatted(.dateTime.month(.wide).day()))"
        case .preset: "Custom"
        }
    }

    private var reminders: [String] {
        let chosen = event.reminders?.useDefault == false ? event.reminders?.overrides ?? [] : eventStore.calendar(of: event)?.defaultReminders ?? []
        return chosen.sorted { $0.minutes < $1.minutes }.map { reminder in
            let before = Duration.seconds(reminder.minutes * 60).formatted(.units(allowed: [.weeks, .days, .hours, .minutes], width: .wide))
            return (reminder.minutes == 0 ? "At start" : "\(before) before") + (reminder.method == .email ? " by email" : "")
        }
    }

    private static func symbol(_ response: Event.Response?) -> String {
        switch response {
        case .accepted: "checkmark.circle.fill"
        case .declined: "xmark.circle.fill"
        case .tentative: "questionmark.circle.fill"
        default: "circle"
        }
    }

    private static func color(_ response: Event.Response?) -> Color {
        switch response {
        case .accepted: accepted
        case .declined: .nowLine
        case .tentative: Tone.yellow.faint
        default: .muted
        }
    }

    private static func plain(_ html: String) -> String {
        html.replacing(/<br\s*\/?>|<\/p>|<\/li>/.ignoresCase(), with: "\n")
            .replacing(/<[^>]+>/, with: "")
            .replacing("&nbsp;", with: " ").replacing("&lt;", with: "<").replacing("&gt;", with: ">")
            .replacing("&quot;", with: "\"").replacing("&#39;", with: "'").replacing("&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
