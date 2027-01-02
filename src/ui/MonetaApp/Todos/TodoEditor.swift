import Moneta
import SwiftUI

struct TodoEditor: View {
    enum Panel { case due, category, repeats, length, alerts }

    static let newStep = "new"
    private static let titleSize: CGFloat = 22

    let todo: Todo
    private let new: Bool
    @State private var initial: TodoForm
    @State private var form: TodoForm
    @State private var editing: Bool
    @State private var open: Panel?
    @State private var stepsOpen = false
    @State private var customRepeat = false
    @State private var nextStep = TodoForm.Step(title: "")
    @State private var titleHint: String
    @State private var closing = false
    @State private var discarded: TodoForm?
    @State private var pageBelow = false
    @State private var pageHeight: CGFloat = 0
    @State private var deleting = false
    @State private var titleWidth: CGFloat = 0
    @FocusState private var focus: EventEditor.Field?

    init(todo: Todo) {
        self.todo = todo
        let form = TodoForm(todo, steps: todoStore.steps(of: todo)), draft = todoStore.draft
        new = draft != nil
        _initial = State(initialValue: form)
        _form = State(initialValue: draft ?? form)
        _editing = State(initialValue: draft != nil)
        _titleHint = State(initialValue: draft == nil ? "To-do" : "New to-do")
    }

    private var titled: Bool { !form.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var changed: Bool { new ? titled : finishedForm != initial }
    private var current: Todo { todoStore.todos.first { $0.id == todo.id } ?? todo }
    private var done: Bool { todoStore.isDone(current) }
    private var category: Category { todoStore.category(of: todo, in: form.list) }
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
        Card(closing: closing, paged: [.repeats, .length, .alerts].contains(open), target: target, pageHeight: pageHeight, typing: new, leave: leave) {
            if todoStore.opened?.id == todo.id { todoStore.opened = nil }
            if let discarded { eventStore.discard("To-do discarded") { todoStore.compose(todo, as: discarded) } }
        } header: {
            title
        } rows: {
            rows
        } actions: {
            TodoActions(form: $form, tone: tone, editing: editing, toggle: toggle, edit: edit, duplicate: duplicate)
        } page: { footer in
            SlidingPage(title: pageTitle, footer: footer, moreBelow: $pageBelow, height: $pageHeight, back: back) { choices }
        }
        .task { if new { focus = .title } }
        .onChange(of: form.repeats) { form.startRepeating() }
        .onOpenURL { if WidgetLink($0)?.leavesCard == true { close(save: true) } }
        .sensoryFeedback(.selection, trigger: open)
        .hotReload()
    }

    @ViewBuilder private var rows: some View {
        StepRows(steps: $form.steps, next: $nextStep, open: $stepsOpen, editable: editing, accent: accent, focus: $focus, edit: edit)
        DueRow(due: $form.due, open: open == .due, editable: editing, accent: accent, schedule: !new && form.due == nil && eventStore.schedulable(current) ? { schedule() } : nil, toggle: { toggle(.due) })
        if options.count > 1 {
            CategoryRow(list: $form.list, category: category, options: options, open: open == .category, editable: editing, accent: accent, toggle: { toggle(.category) })
        }
        NoteRow(notes: $form.notes, owned: true, editable: editing, accent: tone.ink, focus: $focus, edit: edit)
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            mark.besideTitle(Self.titleSize)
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
                if !new { TitleTrash(name: "to-do", titleWidth: titleWidth, wide: $deleting, delete: delete) }
                if editing { save } else { pencil }
            }
            .besideTitle(Self.titleSize)
        }
    }

    @ViewBuilder private var mark: some View {
        if new {
            Circle().fill(accent).frame(width: 12, height: 12).frame(width: 22)
        } else {
            TitleCheckbox(done: done) { todoStore.toggle(current) }
        }
    }

    private var save: some View {
        ReadyButton(title: new ? "Create" : "Save", ready: changed, tone: tone) { close(save: true) }
    }

    private var pencil: some View {
        Button { edit {} } label: { Image(systemName: "pencil").pill(accent) }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Edit to-do")
    }

    private var pageTitle: String {
        if open == .length { return "Duration" }
        if open == .alerts { return "Remind me" }
        return customRepeat ? "Custom repeat" : "Repeat"
    }

    @ViewBuilder private var choices: some View {
        if open == .length {
            LengthSetter(minutes: $form.minutes, tone: tone)
        } else if open == .alerts {
            ReminderPage(reminders: form.alerts, start: form.due?.start ?? .now, outlook: eventStore.isOutlook(eventStore.todoHome?.id), accent: accent) { form.toggleAlert($0) }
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

    private func leave(save: Bool) {
        guard new, !titled || !save else { return close(save: save) }
        discarded = titled ? finishedForm : nil
        closing = true
    }

    private func close(save: Bool) {
        guard !closing else { return }
        if save, editing, changed {
            let form = finishedForm
            guard titled else {
                titleHint = "Add a title first"
                focus = .title
                return
            }
            let edited = form.todo(from: todo, initial: initial)
            if new {
                todoStore.add(edited, steps: form.steps, reminders: form.reminders)
            } else {
                todoStore.change(todo, to: edited, steps: form.steps, reminders: form.reminders)
            }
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
        todoStore.delete(todo)
        closing = true
    }
}
