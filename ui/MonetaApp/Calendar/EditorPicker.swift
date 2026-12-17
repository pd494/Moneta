import Moneta
import SwiftUI

struct EditorPicker: View {
    enum Chrome { case pushed, panel }

    private static let lengths = [15, 30, 45, 60, 90, 120]

    let page: EventEditor.Page
    let chrome: Chrome
    @Binding var form: EventForm
    @Binding var times: EventStore.Sketch
    @Binding var editingEnd: Bool
    @Binding var month: Date
    var focus: FocusState<EventEditor.Field?>.Binding
    let existing: Bool
    let back: String
    let go: (EventEditor.Page?) -> Void
    let done: () -> Void
    let delete: () -> Void

    private var surface: Color { chrome == .pushed ? .field : .white }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if chrome == .pushed { pushedHeader } else { panelHeader }
            content
        }
        .hotReload()
    }

    static func segment(_ labels: [String], selected: Int, fill: Color = Color(0xEEEEF2), size: CGFloat = 14, pick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                Button { pick(index) } label: {
                    Text(label)
                        .font(.allo(size, weight: 650))
                        .foregroundStyle(index == selected ? Color.cardInk : Color.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if index == selected {
                                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white).shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(fill, in: .rect(cornerRadius: 14, style: .continuous))
        .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.25), value: selected)
        .sensoryFeedback(.selection, trigger: selected)
    }

    private var pushedHeader: some View {
        HStack(spacing: 10) {
            Button { go(nil) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .bold))
                    Text(back).lineLimit(1)
                }
                .font(.allo(15, weight: 650))
                .foregroundStyle(Color.violet)
                .padding(.leading, 10)
                .padding(.trailing, 12)
                .frame(height: 34)
                .background(Color.violetWash, in: .capsule)
            }
            .buttonStyle(PressStyle())
            .layoutPriority(-1)
            Spacer(minLength: 0)
            title.font(.allo(15, weight: 700)).foregroundStyle(Color.cardInk)
        }
        .frame(minHeight: 34)
        .padding(.top, 2)
        .padding(.bottom, 12)
    }

    private var panelHeader: some View {
        HStack(spacing: 8) {
            if page == .custom {
                Button("‹ Reminders") { go(.reminders) }.foregroundStyle(Color.violet)
            }
            title
            Spacer(minLength: 0)
            Button("Done", action: done)
                .font(.allo(14.5, weight: 650))
                .foregroundStyle(Color.violet)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .font(.allo(15, weight: 700))
        .foregroundStyle(Color.cardInk)
        .frame(height: 28)
        .padding(.bottom, 10)
    }

    @ViewBuilder private var title: some View {
        switch page {
        case .time:
            Self.segment(["Starts", "Ends"], selected: editingEnd ? 1 : 0, size: 13) { editingEnd = $0 == 1 }.frame(width: 190)
        case .date:
            HStack(spacing: 6) {
                Button { shiftMonth(-1) } label: { chevron("chevron.left") }.accessibilityLabel("Previous month")
                Text(month.formatted(.dateTime.month(.wide).year()))
                Button { shiftMonth(1) } label: { chevron("chevron.right") }.accessibilityLabel("Next month")
            }
        case .calendar: Text("Calendar")
        case .repeats: Text("Repeat")
        case .reminders: Text("Reminders")
        case .custom: Text("Custom")
        case .meet: Text("Video call")
        case .more: Text("More")
        default: EmptyView()
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .time: timePage
        case .date: datePage
        case .calendar: calendarPage
        case .repeats: repeatPage
        case .reminders: reminderPage
        case .custom:
            ReminderRuler(reminders: $form.reminders, surface: surface, focus: focus) { go(.reminders) }
        case .meet: meetPage
        case .more: morePage
        default: EmptyView()
        }
    }

    private var timePage: some View {
        VStack(spacing: 10) {
            TimeWheel(time: editingEnd ? endTime : startTime, surface: surface)
            HStack(spacing: 6) {
                ForEach(Self.lengths, id: \.self) { length in
                    let on = Int(times.end.timeIntervalSince(times.start) / 60) == length
                    Button {
                        withAnimation(EventEditor.push) { times.end = times.start + TimeInterval(length * 60) }
                    } label: {
                        Text(length < 60 ? "\(length)m" : length % 60 == 0 ? "\(length / 60)h" : "\(Double(length) / 60, format: .number)h")
                            .font(.allo(13.5, weight: 650, digits: true))
                            .foregroundStyle(on ? .white : Color.cardInk)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(on ? Color.violet : surface, in: .rect(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("\(length) minutes")
                }
            }
        }
    }

    private var startTime: Binding<Date> {
        Binding { times.start } set: { start in
            let length = times.end.timeIntervalSince(times.start)
            times.start = start
            times.end = start + length
        }
    }

    private var endTime: Binding<Date> {
        Binding { times.end } set: { end in
            times.end = end > times.start ? end : times.start + 900
        }
    }

    private var datePage: some View {
        let calendar = Calendar.current
        let first = calendar.dateInterval(of: .month, for: month)!.start
        let lead = (calendar.component(.weekday, from: first) + 5) % 7
        let count = calendar.range(of: .day, in: .month, for: first)!.count
        let cells: [Date?] = Array(repeating: nil, count: lead) + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: first)! }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
            ForEach(Array("MTWTFSS".enumerated()), id: \.offset) { _, letter in
                Text(String(letter)).font(.allo(11.5, weight: 600)).foregroundStyle(Color.soft).frame(height: 22)
            }
            ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                if let day {
                    let selected = calendar.isDate(day, inSameDayAs: times.start)
                    let today = calendar.isDateInToday(day)
                    Button { move(to: day) } label: {
                        Text(day.formatted(.dateTime.day()))
                            .font(.allo(15, weight: today && !selected ? 800 : 600, digits: true))
                            .foregroundStyle(selected ? .white : today ? Color.violet : Color.cardInk)
                            .frame(width: 34, height: 34)
                            .background(selected ? Color.violet : .clear, in: .circle)
                            .frame(maxWidth: .infinity)
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                } else {
                    Color.clear.frame(height: 34)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(chrome == .panel ? Color.white : .clear, in: .rect(cornerRadius: 20, style: .continuous))
    }

    private var calendarPage: some View {
        list(eventStore.writable.map(\.id)) { id in
            let entry = eventStore.writable.first { $0.id == id }!
            item(on: form.calendar == id) {
                form.calendar = id
                finish()
            } label: {
                HStack(spacing: 12) {
                    Circle().fill(Tone(hex: entry.backgroundColor).faint).frame(width: 12, height: 12)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.name)
                        Text(entry.primary == true ? entry.id : entry.accessRole == .owner ? "Yours" : "Shared with you")
                            .font(.allo(12.5, weight: 500)).foregroundStyle(Color.soft)
                    }
                }
            }
        }
    }

    private var repeatPage: some View {
        let options: [EventForm.Repeat] = [.never] + EventForm.presets.map(EventForm.Repeat.preset) + (form.repeats == .custom ? [.custom] : [])
        return list(options) { option in
            item(on: form.repeats == option) {
                form.repeats = option
                finish()
            } label: {
                Text(form.repeatText(option, start: times.start))
            }
        }
    }

    private var reminderPage: some View {
        let custom = form.reminders.filter { !EventForm.quickReminders.contains($0) }
        let options = [-1] + EventForm.quickReminders + custom + [-2]
        return list(options) { minutes in
            switch minutes {
            case -1:
                item(on: form.reminders.isEmpty) { form.reminders = [] } label: { Text("None") }
            case -2:
                item(on: false) { go(.custom) } label: {
                    HStack {
                        Text("Custom…").font(.allo(15.5, weight: 650)).foregroundStyle(Color.violet)
                        Spacer()
                        Image(systemName: "arrow.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.arrow)
                    }
                }
            default:
                item(on: form.reminders.contains(minutes)) { toggle(minutes) } label: {
                    Text(minutes == 0 ? "At time of event" : EventForm.reminderText(minutes))
                }
            }
        }
    }

    private var meetPage: some View {
        Button { form.meet.toggle() } label: {
            HStack(spacing: 12) {
                Image(systemName: "video.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color(0x2E9D5B))
                    .frame(width: 40, height: 40)
                    .background(Color(0xE3F3E8), in: .rect(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Google Meet").font(.allo(16, weight: 650)).foregroundStyle(Color.cardInk)
                    Text(form.meet ? "A link is added" : "Adds a link when you save").font(.allo(12.5, weight: 500)).foregroundStyle(Color.soft)
                }
                Spacer()
                Toggle("Google Meet", isOn: $form.meet).labelsHidden().tint(Color.violet).allowsHitTesting(false)
            }
            .padding(14)
            .background(surface, in: .rect(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }

    private var morePage: some View {
        VStack(alignment: .leading, spacing: 14) {
            setting("Show as") {
                Self.segment(["Busy", "Free"], selected: form.busy ? 0 : 1, fill: segmentFill) { form.busy = $0 == 0 }
            }
            setting("Visibility") {
                Self.segment(EventForm.visibilities.map(\.1), selected: EventForm.visibilities.firstIndex { $0.0 == form.visibility } ?? 0, fill: segmentFill) {
                    form.visibility = EventForm.visibilities[$0].0
                }
            }
            setting("Color") {
                HStack(spacing: 10) {
                    ForEach(EventForm.colors, id: \.id) { color in
                        let on = form.color == color.id
                        Button { form.color = on ? nil : color.id } label: {
                            Circle()
                                .fill(Color(color.hex))
                                .frame(width: 30, height: 30)
                                .padding(4)
                                .overlay { if on { Circle().stroke(Color(color.hex), lineWidth: 2) } }
                                .padding(-4)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("Color \(color.id)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .sensoryFeedback(.selection, trigger: form.color)
            }
            setting("Time zone") {
                Text(TimeZone.current.localizedName(for: .generic, locale: .current) ?? TimeZone.current.identifier)
                    .font(.allo(14.5, weight: 600))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(chrome == .panel ? Color.white : Color.field, in: .rect(cornerRadius: 14, style: .continuous))
            }
            if existing {
                Button(role: .destructive, action: delete) {
                    Text("Delete event")
                        .font(.allo(15, weight: 650))
                        .foregroundStyle(Color.nowLine)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Color.nowLine.opacity(0.08), in: .capsule)
                }
                .buttonStyle(PressStyle())
                .padding(.top, 4)
            }
        }
        .font(.allo(15, weight: 600))
        .foregroundStyle(Color.cardInk)
    }

    private var segmentFill: Color { chrome == .panel ? Color(0xE9E9EE) : Color(0xEEEEF2) }

    private func setting(_ label: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 84, alignment: .leading)
            control()
        }
    }

    @ViewBuilder private func list<Item: Hashable>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        let stack = VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                row(item)
                if index < items.count - 1 { Color.hairline.frame(height: 1) }
            }
        }
        .background(surface, in: .rect(cornerRadius: 20, style: .continuous))
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        if chrome == .panel {
            ScrollView { stack }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).frame(maxHeight: 270).fixedSize(horizontal: false, vertical: true)
        } else {
            stack
        }
    }

    private func item(on: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                label()
                Spacer(minLength: 0)
                if on {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .heavy)).foregroundStyle(Color.violet)
                }
            }
            .font(.allo(15.5, weight: 550))
            .foregroundStyle(Color.cardInk)
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .frame(minHeight: chrome == .pushed ? 42 : 46)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: on)
    }

    private func toggle(_ minutes: Int) {
        if let index = form.reminders.firstIndex(of: minutes) {
            form.reminders.remove(at: index)
        } else if form.reminders.count < EventForm.mostReminders {
            form.reminders = (form.reminders + [minutes]).sorted()
        }
    }

    private func chevron(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .heavy))
            .foregroundStyle(Color.violet)
            .frame(width: 30, height: 30)
            .contentShape(.rect)
    }

    private func finish() {
        if chrome == .pushed { go(nil) } else { done() }
    }

    private func shiftMonth(_ by: Int) {
        withAnimation(.easeOut(duration: 0.2)) { month = Calendar.current.date(byAdding: .month, value: by, to: month)! }
    }

    private func move(to day: Date) {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: times.start), to: day).day!
        withAnimation(EventEditor.push) {
            times.start = calendar.date(byAdding: .day, value: days, to: times.start)!
            times.end = calendar.date(byAdding: .day, value: days, to: times.end)!
        }
    }
}
