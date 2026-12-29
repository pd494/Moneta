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
    @State private var deleting = false
    @State private var titleWidth: CGFloat = 0
    @FocusState private var focus: EventEditor.Field?

    init(todo: Todo) {
        self.todo = todo
        let form = TodoForm(todo, steps: todoStore.steps(of: todo))
        _initial = State(initialValue: form)
        _form = State(initialValue: form)
    }

    private var changed: Bool { finishedForm != initial }
    private var current: Todo { todoStore.todos.first { $0.id == todo.id } ?? todo }
    private var reminds: Bool { todo.listId == Category.reminders.id }
    private var done: Bool { reminds ? phoneReminders.isDone(todo.id) : todoStore.isDone(current) }
    private var category: Category { reminds ? .reminders(look: todoStore.look(of: .reminders)) : todoStore.category(of: todo, in: form.list) }
    private var options: [Category] { todoStore.lists.map { todoStore.category(of: todo, in: $0.id) } }
    private var tone: Tone { category.tone }
    private var accent: Color { tone.faint }

    private var finishedForm: TodoForm { form.finished(adding: nextStep) }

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
            if !reminds { TodoActions(form: $form, tone: tone, editing: editing, toggle: toggle, edit: edit, duplicate: duplicate) }
        } page: { footer in
            SlidingPage(title: pageTitle, footer: footer, moreBelow: $pageBelow, height: $pageHeight, back: back) { choices }
        }
        .onChange(of: form.repeats) { form.startRepeating() }
        .onOpenURL { if WidgetLink($0)?.leavesCard == true { close(save: true) } }
        .sensoryFeedback(.selection, trigger: open)
        .hotReload()
    }

    @ViewBuilder private var rows: some View {
        if !reminds { StepRows(steps: $form.steps, next: $nextStep, open: $stepsOpen, editable: editing, accent: accent, focus: $focus, edit: edit) }
        DueRow(due: $form.due, open: open == .due, editable: editing, accent: accent, schedule: !reminds && eventStore.schedulable(current) ? { schedule() } : nil, toggle: { toggle(.due) })
        if !reminds, options.count > 1 {
            CategoryRow(list: $form.list, category: category, options: options, open: open == .category, editable: editing, accent: accent, toggle: { toggle(.category) })
        }
        NoteRow(notes: $form.notes, owned: true, editable: editing, accent: tone.ink, focus: $focus, edit: edit)
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Group {
                if reminds, phoneReminders.repeats(todo.id) {
                    RepeatMark().frame(width: 22, height: 22)
                } else {
                    TitleCheckbox(done: done) { if reminds { phoneReminders.toggle(todo.id) } else { todoStore.toggle(current) } }
                }
            }
            .besideTitle(Self.titleSize)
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
                }
            }
            .typed(in: .text(Self.titleSize, weight: 600), tint: accent)
            .alignmentGuide(.firstTextBaseline) { _ in UIFont.text(Self.titleSize, weight: 600).ascender }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { titleWidth = $0 }
            .opacity(deleting ? 0 : 1)
            HStack(spacing: 8) {
                TitleTrash(name: "to-do", titleWidth: titleWidth, wide: $deleting, delete: delete)
                if editing { save } else { pencil }
            }
            .besideTitle(Self.titleSize)
        }
    }

    private var save: some View {
        ReadyButton(title: "Save", ready: changed, tone: tone) { close(save: true) }
    }

    private var pencil: some View {
        Button { edit {} } label: { Image(systemName: "pencil").pill(accent) }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Edit to-do")
    }

    private var pageTitle: String {
        if open == .length { return "Duration" }
        return customRepeat ? "Custom repeat" : "Repeat"
    }

    @ViewBuilder private var choices: some View {
        if open == .length {
            LengthSetter(minutes: $form.minutes, tone: tone)
        } else {
            RepeatPicker(repeats: $form.repeats, customizing: $customRepeat, start: form.due?.start ?? .now, accent: accent, picked: { toggle(.repeats) })
        }
    }

    private func edit(_ change: () -> Void) {
        withAnimation(.change) { editing = true }
        change()
    }

    private func toggle(_ panel: Panel) {
        if panel == .repeats, open != .repeats { customRepeat = form.repeats.isCustom() }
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
            let new = form.todo(from: todo, initial: initial)
            if reminds { phoneReminders.change(todo, to: new) } else { todoStore.change(todo, to: new, steps: form.steps) }
        }
        closing = true
    }

    private func schedule() {
        close(save: true)
        if closing { Task { await eventStore.schedule(current) } }
    }

    private func duplicate() {
        todoStore.duplicate(current)
        closing = true
    }

    private func delete() {
        if reminds { phoneReminders.delete(todo.id) } else { todoStore.delete(todo) }
        closing = true
    }
}
