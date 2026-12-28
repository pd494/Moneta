import Moneta
import SwiftUI

struct TodoEditor: View {
    enum Panel { case due, category, repeats, length }

    static let newStep = "new"
    private static let titleSize: CGFloat = 22

    let todo: Todo
    @State private var initial: TodoForm
    @State private var form: TodoForm
    @State private var editing = false
    @State private var open: Panel?
    @State private var stepsOpen = false
    @State private var customRepeat = false
    @State private var nextStep = TodoForm.Step(title: "")
    @State private var titleHint = "To-do"
    @State private var closing = false
    @State private var pageBelow = false
    @State private var pageHeight: CGFloat = 0
    @FocusState private var focus: EventEditor.Field?

    init(todo: Todo) {
        self.todo = todo
        let form = TodoForm(todo, steps: todoStore.steps(of: todo), planned: eventStore.planned(todo))
        _initial = State(initialValue: form)
        _form = State(initialValue: form)
    }

    private var changed: Bool { finishedForm != initial }
    private var current: Todo { todoStore.todos.first { $0.id == todo.id } ?? todo }
    private var planned: Bool { todo.due == nil && initial.due != nil }
    private var done: Bool { todoStore.isDone(current) }
    private var category: Category { todoStore.category(of: todo, in: form.list) }
    private var options: [Category] { todoStore.lists.map { todoStore.category(of: todo, in: $0.id) } }
    private var tone: Tone { category.tone }
    private var accent: Color { tone.faint }

    private var finishedForm: TodoForm {
        var form = form
        form.steps.append(nextStep)
        form.steps = form.steps.compactMap { step in
            let title = step.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            return TodoForm.Step(id: step.id, title: title)
        }
        return form
    }

    private var target: String? {
        switch focus {
        case .notes: NoteRow.scrollTarget
        case .step(let id): id
        default: nil
        }
    }

    var body: some View {
        Card(closing: closing, paged: open == .repeats || open == .length, target: target, pageHeight: pageHeight, leave: close) {
            if todoStore.opened?.id == todo.id { todoStore.opened = nil }
        } header: {
            title
        } rows: {
            rows
        } actions: {
            TodoActions(form: $form, tone: tone, toggle: toggle, edit: edit, delete: delete) {
                popups.ask(PopupQuestion(title: "Delete this to-do?", choices: [PopupChoice(title: "Delete", destructive: true, run: delete)]))
            }
        } page: { footer in
            SlidingPage(title: pageTitle, footer: footer, moreBelow: $pageBelow, height: $pageHeight, back: back) { choices }
        }
        .onChange(of: form.repeats) { form.startRepeating() }
        .onOpenURL { if WidgetLink($0)?.leavesCard == true { close(save: true) } }
        .sensoryFeedback(.selection, trigger: open)
        .hotReload()
    }

    @ViewBuilder private var rows: some View {
        if let issue = todo.issue { IssueLink(issue: issue) }
        StepRows(steps: $form.steps, next: $nextStep, open: $stepsOpen, editable: editing, accent: accent, focus: $focus, edit: edit)
        DueRow(due: $form.due, minutes: planned ? form.minutes ?? todo.blockMinutes : nil, block: planned ? nil : eventStore.drawn.blocks[todo.id], open: open == .due, editable: editing, accent: accent, toggle: { toggle(.due) })
        if options.count > 1 {
            CategoryRow(list: $form.list, category: category, options: options, open: open == .category, editable: editing, accent: accent, toggle: { toggle(.category) })
        }
        NoteRow(notes: $form.notes, owned: true, editable: editing, accent: tone.ink, focus: $focus, edit: edit)
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Checkbox(done: done) { todoStore.toggle(current) }
                .scaleEffect(22 / Grid.mark)
                .frame(width: 22, height: 22)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + Self.titleSize * 0.35 * textSize.scale }
                .accessibilityElement()
                .accessibilityLabel(done ? "Mark as not done" : "Mark as done")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { todoStore.toggle(current) }
            Group {
                if editing {
                    TextField("", text: $form.title, prompt: Text(titleHint).font(.text(Self.titleSize, weight: 400)).foregroundStyle(Color.muted), axis: .vertical)
                        .lineLimit(1...(focus == nil ? 8 : 4))
                        .fixedSize(horizontal: false, vertical: true)
                        .focused($focus, equals: .title)
                        .submitLabel(.done)
                        .onReturn(in: $form.title) { _ in focus = nil }
                } else {
                    CopyText(text: form.title, font: .text(Self.titleSize, weight: 600), accent: tone.ink, struck: done)
                        .alignmentGuide(.firstTextBaseline) { _ in UIFont.text(Self.titleSize, weight: 600).ascender }
                }
            }
            .typed(in: .text(Self.titleSize, weight: 600), tint: accent)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            if editing {
                save
            } else {
                HStack(spacing: 8) {
                    button("plus.square.on.square", "Duplicate", action: duplicate)
                    button("pencil", "Edit to-do") { edit {} }
                }
            }
        }
    }

    private var save: some View {
        ReadyButton(title: "Save", ready: changed, tone: tone) { close(save: true) }
    }

    private func button(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).pill(accent) }
            .buttonStyle(PressStyle())
            .accessibilityLabel(name)
    }

    private var pageTitle: String {
        if open == .length { return "How long it takes" }
        return customRepeat ? "Custom repeat" : "Repeat"
    }

    @ViewBuilder private var choices: some View {
        if open == .length {
            VStack(spacing: 0) {
                Choice(title: "Not set", on: form.minutes == nil, accent: accent) { pick(nil) }
                ForEach(Set(TodoForm.lengths + [form.minutes].compactMap(\.self)).sorted(), id: \.self) { minutes in
                    Choice(title: Todo.length(minutes), on: form.minutes == minutes, accent: accent) { pick(minutes) }
                }
            }
        } else {
            RepeatPicker(repeats: $form.repeats, customizing: $customRepeat, start: form.due?.start ?? .now, accent: accent) { toggle(.repeats) }
        }
    }

    private func pick(_ minutes: Int?) {
        form.minutes = minutes
        toggle(.length)
    }

    private func edit(_ change: () -> Void) {
        withAnimation(.change) { editing = true }
        change()
    }

    private func toggle(_ panel: Panel) {
        if panel == .repeats, open != .repeats { customRepeat = form.repeats.every != nil }
        withAnimation(.change) {
            editing = true
            open = open == panel ? nil : panel
        }
    }

    private func back() {
        guard let open else { return }
        guard open == .repeats, customRepeat else { return toggle(open) }
        withAnimation(.change) { customRepeat = false }
    }

    private func close(save: Bool) {
        guard !closing else { return }
        if save, editing, changed {
            let form = finishedForm
            guard !form.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                titleHint = "Add a title first"
                focus = .title
                return
            }
            let changes = form.todo(from: todo, initial: initial)
            todoStore.change(todo, to: changes, steps: form.steps)
            if planned, form.due != initial.due || form.minutes != initial.minutes {
                if let due = form.due, due.timed {
                    eventStore.block(changes, at: due.start, length: form.minutes == initial.minutes ? nil : changes.blockLength)
                } else if form.due != initial.due {
                    eventStore.unblock(todo)
                }
            }
        }
        closing = true
    }

    private func duplicate() {
        todoStore.duplicate(current)
        closing = true
    }

    private func delete() {
        todoStore.delete(todo)
        closing = true
    }
}
