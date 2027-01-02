import Moneta
import SwiftUI

struct DueRow: View {
    private static let morning = 9

    @Binding var due: Due?
    let open: Bool
    let editable: Bool
    let accent: Color
    var prefix = ""
    var schedule: (() -> Void)?
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                Line(symbol: "calendar", tint: open ? accent : .soft) {
                    HStack(spacing: 8) {
                        RowText(due.map { prefix + $0.text } ?? "Add a date", on: due != nil)
                        if editable { Chevron(open: open, accent: accent) }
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
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        quick("Today", 0)
                        quick("Tomorrow", 1)
                        if daysToNextWeek > 1 { quick("Next week", daysToNextWeek) }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                if due != nil {
                    Button { due = nil } label: { Image(systemName: "xmark").pill(Color.muted, fill: Color.chipFill) }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("Remove the date")
                }
            }
            .padding(.leading, 42)
            .padding(.trailing, 6)
            .zIndex(1)
            DatePicker("Date", selection: date, displayedComponents: timed.wrappedValue ? [.date, .hourAndMinute] : .date)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .frame(height: 170)
                .clipped()
                .contentShape(.rect)
            Toggle(isOn: timed) { Text("Time").font(.row).foregroundStyle(Color.cardInk) }
                .tint(accent)
                .padding(.leading, 42)
                .padding(.trailing, 8)
                .padding(.bottom, 10)
            if let schedule {
                Button(action: schedule) {
                    Text("Auto schedule")
                        .font(.row)
                        .foregroundStyle(Color.cardInk)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(RowPress())
                .padding(.leading, 42)
                .padding(.trailing, 8)
                .padding(.bottom, 10)
                .onAppear(perform: TodoJudge.prepare)
            }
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
    let category: Category
    let options: [Category]
    let open: Bool
    let editable: Bool
    let accent: Color
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 14) {
                    CategoryIcon(category: category, size: 16)
                        .foregroundStyle(category.tone.faint)
                        .frame(width: 22, height: 24)
                    RowText(category.name)
                    if editable { Chevron(open: open, accent: accent) }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 6)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            if open {
                VStack(spacing: 0) {
                    ForEach(options) { option in
                        Choice(title: option.name, dot: option.tone.faint, on: option.id == category.id, accent: accent) { pick(todoStore.home(option)) }
                    }
                }
                .padding(.top, -8)
                .padding(.leading, 36)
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
                        .padding(.leading, steps.isEmpty ? 6 : 42)
                        .padding(.trailing, 6)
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
        return Button { withAnimation(.change) { open.toggle() } } label: {
            Line(symbol: "checklist", tint: open ? accent : .soft) {
                HStack(spacing: 8) {
                    RowText("Subtasks")
                    Text(done == steps.count ? "All done" : "\(done)/\(steps.count)")
                        .font(.row)
                        .foregroundStyle(Color.muted)
                        .contentTransition(.numericText(value: Double(done)))
                        .animation(.change, value: done)
                        .fixedSize()
                    Chevron(open: open, accent: accent)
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
                IconButton(symbol: "xmark", label: "Remove \(step.wrappedValue.title)", width: 36, height: Self.row) { remove(id) }
                    .buttonStyle(PressStyle())
                    .padding(.trailing, -10)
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
            TextField("", text: $next.title, prompt: Text("Add a subtask").foregroundStyle(Color.muted), axis: .vertical)
                .modifier(StepField(id: TodoEditor.newStep, accent: accent, focus: focus))
                .onChange(of: next.title) { _, typed in if typed.contains(where: \.isNewline) { add(typed) } }
        }
        .frame(minHeight: Self.row)
        .id(TodoEditor.newStep)
    }

    private func field(_ text: Binding<String>, prompt: String, id: String, submit: @escaping () -> Void) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundStyle(Color.muted), axis: .vertical)
            .modifier(StepField(id: id, accent: accent, focus: focus))
            .onReturn(in: text) { _ in submit() }
    }

    // What is typed after the return key can arrive together with it, so the rest stays in the field.
    private func add(_ typed: String) {
        let lines = typed.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let finished = lines.dropLast().filter { !$0.allSatisfy(\.isWhitespace) }
        next = TodoForm.Step(title: lines[lines.count - 1])
        if finished.isEmpty { Task { focus.wrappedValue = nil } }
        withAnimation(.change) { steps += finished.map { TodoForm.Step(title: $0) } }
    }

    private func remove(_ id: String) {
        if focus.wrappedValue == .step(id) { focus.wrappedValue = .step(TodoEditor.newStep) }
        withAnimation(.change) { steps.removeAll { $0.id == id } }
    }
}

private struct StepField: ViewModifier {
    let id: String
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding

    func body(content: Content) -> some View {
        content
            .focused(focus, equals: .step(id))
            .fixedSize(horizontal: false, vertical: true)
            .typed(in: .row, tint: accent)
            .alignmentGuide(.firstTextBaseline) { _ in UIFont.text(15, weight: 400).ascender }
            .submitLabel(.next)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TodoActions: View {
    @Binding var form: TodoForm
    let tone: Tone
    let editing: Bool
    let toggle: (TodoEditor.Panel) -> Void
    let edit: (() -> Void) -> Void
    let duplicate: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                chips(repeats: true)
                chips()
                chips(length: false)
            }
            Spacer(minLength: 0)
            if !editing {
                Button(action: duplicate) { Image(systemName: "plus.square.on.square").pill(Color.muted, fill: Color.chipFill) }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Duplicate")
            }
        }
        .animation(.change, value: form)
        .padding(.horizontal, 6)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .hotReload()
    }

    private func chips(repeats: Bool = false, length: Bool = true) -> some View {
        HStack(spacing: 10) {
            chip("arrow.trianglehead.2.clockwise", "Repeat", text: repeats ? form.repeats.short : nil, tone: form.repeats == .never ? nil : tone, value: form.repeats.short ?? "Never") { toggle(.repeats) }
            if form.due != nil, eventStore.todoHome != nil {
                let count = form.alerts.count
                chip(count == 0 ? "bell" : "bell.fill", "Alerts", text: count == 0 ? nil : "\(count)", tone: count == 0 ? nil : tone, value: count == 0 ? "None" : EventForm.alertText(form.alerts)) { toggle(.alerts) }
            }
            chip("timer", "Duration", text: length ? form.minutes.map(LengthSetter.text) : nil, tone: form.minutes == nil ? nil : tone, value: form.minutes.map(LengthSetter.text) ?? "Not set") { toggle(.length) }
        }
    }

    private func chip(_ symbol: String, _ name: String, text: String?, tone: Tone?, value: String, action: @escaping () -> Void) -> some View {
        TodoOption(symbol: symbol, name: name, text: text, tone: tone, value: value, action: action)
    }
}

struct TodoOption: View {
    let symbol: String
    let name: String
    var text: String?
    let tone: Tone?
    let value: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                if let text { Text(text) }
            }
            .pill(tone?.label ?? Color.muted, fill: tone?.fill ?? Color.chipFill)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .hotReload()
    }
}

struct TitleCheckbox: View {
    let done: Bool
    let toggle: () -> Void

    var body: some View {
        Checkbox(done: done, toggle: toggle)
            .scaleEffect(22 / Grid.mark)
            .frame(width: 22, height: 22)
            .accessibilityElement()
            .accessibilityLabel(done ? "Mark as not done" : "Mark as done")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle() }
            .hotReload()
    }
}
