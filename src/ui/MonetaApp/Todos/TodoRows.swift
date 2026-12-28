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
                                .font(.text(13, weight: 600))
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
        return Button { due = Due(day, timeOf: due) } label: { Text(name).pill(on ? accent : Color.chipInk, fill: on ? nil : Color.chipFill) }
            .buttonStyle(PressStyle())
            .accessibilityAddTraits(on ? .isSelected : [])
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
                            Image(systemName: "tag").font(.symbol(16, weight: .bold)).foregroundStyle(open ? accent : .soft)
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
    @Binding var open: Bool
    let editable: Bool
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let edit: (() -> Void) -> Void

    var body: some View {
        Group {
            if steps.isEmpty, !open {
                AddRow(symbol: "checklist", prompt: "Add subtasks") {
                    open = true
                    edit { Task { focus.wrappedValue = .step(TodoEditor.newStep) } }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if !steps.isEmpty { fold }
                    if open {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach($steps) { $step in row($step) }
                            if editable { blank }
                        }
                        .padding(.top, steps.isEmpty ? 6 : -4)
                        .padding(.bottom, 6)
                        .padding(.horizontal, 6)
                        .transition(.opacity)
                    }
                }
                .clipped()
            }
        }
        .geometryGroup()
        .hotReload()
    }

    private var fold: some View {
        let saved = todoStore.todos.filter { todo in steps.contains { $0.id == todo.id } }
        let done = saved.count(where: todoStore.isDone)
        return Button { withAnimation(.snappy(duration: 0.3)) { open.toggle() } } label: {
            Line(symbol: "checklist", tint: open ? accent : .soft) {
                HStack(spacing: 8) {
                    RowText("Subtasks")
                    Text(done == steps.count ? "All done" : "\(done)/\(steps.count)")
                        .font(.row)
                        .foregroundStyle(Color.muted)
                        .contentTransition(.numericText(value: Double(done)))
                        .animation(.snappy(duration: 0.25), value: done)
                        .fixedSize()
                    Chevron(open: open, accent: accent).frame(width: 24, height: 24)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Subtasks")
        .accessibilityValue("\(done) of \(steps.count) done, \(open ? "shown" : "hidden")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open.toggle() }
    }

    private func row(_ step: Binding<TodoForm.Step>) -> some View {
        let id = step.wrappedValue.id
        let saved = todoStore.todos.first { $0.id == id }
        let done = saved.map(todoStore.isDone) == true
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            Checkbox(done: done) { if let saved { todoStore.toggle(saved) } }
                .scaleEffect(18 / Grid.mark)
                .frame(width: 22, height: 18)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 * textSize.scale }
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
                        .font(.symbol(11, weight: .bold))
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
        HStack(spacing: 14) {
            Image(systemName: steps.isEmpty ? "checklist" : "plus")
                .font(.symbol(steps.isEmpty ? 16 : 13, weight: .bold))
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
                chips(repeats: true, priority: true)
                chips(priority: true)
                chips()
                chips(length: false)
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

    private func chips(repeats: Bool = false, length: Bool = true, priority: Bool = false) -> some View {
        HStack(spacing: 10) {
            chip("arrow.trianglehead.2.clockwise", "Repeat", text: repeats ? form.repeats.short : nil, tone: form.repeats == .never ? nil : tone, value: form.repeats.short ?? "Never") { toggle(.repeats) }
            chip("timer", "Length", text: length ? form.minutes.map(Todo.length) : nil, tone: form.minutes == nil ? nil : tone, value: form.minutes.map(Todo.length) ?? "Not set") { toggle(.length) }
            chip(form.priority == nil ? "flag" : "flag.fill", "Priority", text: priority ? form.priority?.name : nil, tone: form.priority == nil ? nil : tone, value: form.priority?.name ?? "None") {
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
            .pill(tone?.label ?? Color.hint, fill: tone?.fill ?? Color.chipFill)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}
