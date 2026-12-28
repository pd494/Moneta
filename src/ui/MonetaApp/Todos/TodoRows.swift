import Moneta
import SwiftUI

struct DueRow: View {
    private static let morning = 9

    @Binding var due: Due?
    let block: Date?
    let open: Bool
    let editable: Bool
    let accent: Color
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                Line(symbol: "calendar", tint: open ? accent : .soft) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            RowText(due?.text ?? "Add a date", on: due != nil)
                            if editable { Chevron(open: open, accent: accent).frame(width: 24, height: 24) }
                        }
                        if let block {
                            Text("On your calendar \(Due.name(block)), \(EventForm.clock(block))")
                                .font(.allo(13, weight: 600))
                                .foregroundStyle(Color.soft)
                                .lineLimit(1)
                        }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            if open { picker.transition(.opacity) }
        }
        .clipped()
        .geometryGroup()
        .hotReload()
    }

    private var picker: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                quick("Today", 0)
                quick("Tomorrow", 1)
                if daysToNextWeek > 1 { quick("Next week", daysToNextWeek) }
                Spacer(minLength: 0)
                if due != nil {
                    Button { due = nil } label: { Image(systemName: "xmark").pill(Color.muted, fill: Color.chipFill) }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("Remove the date")
                }
            }
            .padding(.leading, 42)
            .padding(.trailing, 6)
            DatePicker("Date", selection: date, displayedComponents: timed.wrappedValue ? [.date, .hourAndMinute] : .date)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .frame(height: 170)
                .clipped()
            Toggle(isOn: timed) { Text("Time").font(.row).foregroundStyle(Color.cardInk) }
                .tint(accent)
                .padding(.leading, 42)
                .padding(.trailing, 8)
                .padding(.bottom, 10)
        }
        .sensoryFeedback(.selection, trigger: due)
    }

    private func quick(_ name: String, _ days: Int) -> some View {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: .now))!
        let on = due.map { calendar.isDate($0.start, inSameDayAs: day) } == true
        return Button { move(to: day) } label: { Text(name).pill(on ? accent : Color.chipInk, fill: on ? nil : Color.chipFill) }
            .buttonStyle(PressStyle())
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func move(to day: Date) {
        guard let due, due.timed else { return self.due = Due(day, timed: false) }
        let clock = Calendar.current.dateComponents([.hour, .minute], from: due.start)
        self.due = Due(Calendar.current.date(bySettingHour: clock.hour!, minute: clock.minute!, second: 0, of: day)!, timed: true)
    }

    private var daysToNextWeek: Int { (eventStore.weekStart.rawValue - Calendar.current.component(.weekday, from: .now) + 6) % 7 + 1 }

    private var date: Binding<Date> {
        Binding { due?.start ?? .now } set: { due = Due($0, timed: due?.timed == true) }
    }

    private var timed: Binding<Bool> {
        Binding { due?.timed == true } set: { on in
            let day = due?.start ?? .now
            due = Due(on ? Calendar.current.date(bySettingHour: Self.morning, minute: 0, second: 0, of: day)! : day, timed: on)
        }
    }
}

struct CategoryRow: View {
    @Binding var list: String
    let category: Category?
    let open: Bool
    let editable: Bool
    let accent: Color
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 14) {
                    Group {
                        if let category {
                            CategoryIcon(category: category, size: 16)
                        } else {
                            Image(systemName: "tag").font(.system(size: 16, weight: .bold)).foregroundStyle(open ? accent : .soft)
                        }
                    }
                    .frame(width: 22, height: 24)
                    RowText(category?.name ?? "Add a category", on: category != nil)
                    if editable { Chevron(open: open, accent: accent).frame(width: 24, height: 24) }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 6)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            if open {
                VStack(spacing: 0) {
                    Choice(title: "None", on: category == nil, accent: accent) { pick("inbox") }
                    ForEach(todoStore.lists) { option in
                        Choice(title: option.name, dot: option.tone.faint, last: option.id == todoStore.lists.last?.id, on: option.list == list, accent: accent) { pick(option.id) }
                    }
                }
                .padding(.top, -8)
                .padding(.leading, 36)
                .padding(.trailing, 6)
                .padding(.bottom, 10)
            }
        }
        .clipped()
        .geometryGroup()
        .hotReload()
    }

    private func pick(_ id: String) {
        list = id
        toggle()
    }
}

struct StepRows: View {
    private static let row: CGFloat = 36

    @Binding var steps: [TodoForm.Step]
    @Binding var next: TodoForm.Step
    let editable: Bool
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let edit: (() -> Void) -> Void

    var body: some View {
        Group {
            if steps.isEmpty, !editable {
                AddRow(symbol: "checklist", prompt: "Add subtasks") { edit { Task { focus.wrappedValue = .step(TodoEditor.newStep) } } }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach($steps) { $step in row($step) }
                    if editable { blank }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
            }
        }
        .geometryGroup()
        .hotReload()
    }

    private func row(_ step: Binding<TodoForm.Step>) -> some View {
        let id = step.wrappedValue.id
        let saved = todoStore.todos.first { $0.id == id }
        let done = saved.map(todoStore.isDone) == true
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            Checkbox(done: done) { if let saved { todoStore.toggle(saved) } }
                .scaleEffect(18 / Grid.mark)
                .frame(width: 22, height: 18)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                .opacity(saved == nil ? 0.4 : 1)
                .accessibilityElement()
                .accessibilityLabel(step.wrappedValue.title)
                .accessibilityValue(done ? "Done" : "")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if let saved { todoStore.toggle(saved) } }
            if editable {
                field(step.title, prompt: "Subtask", id: id) { focus.wrappedValue = .step(TodoEditor.newStep) }
                Button { remove(id) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.hint)
                        .frame(width: 36, height: Self.row)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .padding(.trailing, -10)
                .accessibilityLabel("Remove \(step.wrappedValue.title)")
            } else {
                Text(step.wrappedValue.title)
                    .font(.row)
                    .strikethrough(done)
                    .foregroundStyle(done ? Color.muted : Color.cardInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minHeight: Self.row)
        .id(id)
    }

    private var blank: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: steps.isEmpty ? "checklist" : "plus")
                .font(.system(size: steps.isEmpty ? 16 : 13, weight: .bold))
                .foregroundStyle(Color.soft)
                .frame(width: 22)
                .accessibilityHidden(true)
            field($next.title, prompt: "Add a subtask", id: TodoEditor.newStep, submit: add)
        }
        .frame(minHeight: Self.row)
        .id(TodoEditor.newStep)
    }

    private func field(_ text: Binding<String>, prompt: String, id: String, submit: @escaping () -> Void) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundStyle(Color.hint), axis: .vertical)
            .focused(focus, equals: .step(id))
            .fixedSize(horizontal: false, vertical: true)
            .font(.row)
            .foregroundStyle(Color.cardInk)
            .tint(accent)
            .submitLabel(.next)
            .onReturn(in: text) { _ in submit() }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func add() {
        guard !next.title.allSatisfy(\.isWhitespace) else { return focus.wrappedValue = nil }
        withAnimation(.snappy(duration: 0.22)) { steps.append(next) }
        next = TodoForm.Step(title: "")
    }

    private func remove(_ id: String) {
        if focus.wrappedValue == .step(id) { focus.wrappedValue = .step(TodoEditor.newStep) }
        withAnimation(.snappy(duration: 0.22)) { steps.removeAll { $0.id == id } }
    }
}

struct TodoActions: View {
    @Binding var form: TodoForm
    let tone: Tone
    let toggle: (TodoEditor.Panel) -> Void
    let edit: (() -> Void) -> Void
    let delete: () -> Void
    let askDelete: () -> Void
    @State private var deleting = false

    var body: some View {
        HStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                chips(repeatText: form.repeats.short)
                chips(repeatText: nil)
            }
            .opacity(deleting ? 0 : 1)
            .allowsHitTesting(!deleting)
            Spacer(minLength: 46)
        }
        .overlay(alignment: .trailing) { HoldToDelete(wide: $deleting, name: "to-do", delete: delete, ask: askDelete) }
        .animation(.snappy(duration: 0.22), value: form)
        .sensoryFeedback(.selection, trigger: form.priority)
        .padding(.horizontal, 6)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .hotReload()
    }

    private func chips(repeatText: String?) -> some View {
        HStack(spacing: 10) {
            chip("arrow.trianglehead.2.clockwise", "Repeat", text: repeatText, tone: form.repeats == .never ? nil : tone, value: form.repeats.short ?? "Never") { toggle(.repeats) }
            chip("timer", "Length", text: form.minutes.map(Todo.length), tone: form.minutes == nil ? nil : tone, value: form.minutes.map(Todo.length) ?? "Not set") { toggle(.length) }
            chip(form.priority == nil ? "flag" : "flag.fill", "Priority", text: form.priority?.name, tone: form.priority?.tone, value: form.priority?.name ?? "None") {
                edit { form.priority = next(after: form.priority) }
            }
        }
    }

    private func next(after priority: Priority?) -> Priority? {
        let order = Priority.order
        return order[(order.firstIndex(of: priority)! + 1) % order.count]
    }

    private func chip(_ symbol: String, _ name: String, text: String?, tone: Tone?, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                if let text { Text(text) }
            }
            .pill(tone.map { $0.faint.mix(with: .black, by: 0.35) } ?? Color.hint, fill: tone?.fill ?? Color.chipFill)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}
