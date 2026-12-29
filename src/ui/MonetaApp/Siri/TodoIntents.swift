import AppIntents
import Moneta

struct TodoEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "To-do"
    static let defaultQuery = TodoQuery()

    let id: String
    let title: String
    let category: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(category)") }

    @MainActor init(_ todo: Todo) {
        (id, title, category) = (todo.id, todo.title, todoStore.category(of: todo).name)
    }
}

struct TodoQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [TodoEntity] {
        try await SiriData.read()
        return todoStore.todos.filter { identifiers.contains($0.id) }.map(TodoEntity.init)
    }

    @MainActor func entities(matching text: String) async throws -> [TodoEntity] {
        try await SiriData.read()
        return SiriData.openTodos.filter { $0.title.localizedStandardContains(text) }.map(TodoEntity.init)
    }

    @MainActor func suggestedEntities() async -> [TodoEntity] {
        guard (try? await SiriData.read()) != nil else { return [] }
        return SiriData.openTodos.map(TodoEntity.init)
    }
}

struct AddTodo: AppIntent {
    static let title: LocalizedStringResource = "Add a To-Do"
    static let description = IntentDescription("Adds a to-do. You can say a date, a time or a category, such as \u{201C}call Mom tomorrow at 5\u{201D}.")

    @Parameter(title: "To-do", requestValueDialog: "What's the to-do?") var text: String

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to my to-dos") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { throw $text.needsValueError("What's the to-do?") }
        try await SiriData.read()
        let todo = await todoStore.read(typed, plain: [], into: Todo.inbox)?.todo ?? Todo(title: typed)
        todoStore.add(todo)
        await todoStore.finishSending(within: SiriData.sending)
        guard todoStore.todos.contains(where: { $0.id == todo.id }) else { throw SiriError.unsaved }
        return .result(dialog: "Added \u{201C}\(todo.title)\u{201D}\(todo.spokenDue).")
    }
}

struct CheckOffTodo: AppIntent {
    static let title: LocalizedStringResource = "Check Off a To-Do"
    static let description = IntentDescription("Marks one of your to-dos as done.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "To-do", requestValueDialog: "Which to-do?") var todo: TodoEntity

    static var parameterSummary: some ParameterSummary { Summary("Check off \(\.$todo)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SiriData.read()
        guard let open = todoStore.todos.first(where: { $0.id == todo.id }) else { throw SiriError.gone }
        let finished = await todoStore.finish(open.id)
        let moved = todoStore.todos.first { $0.id == open.id }.map { $0.due != open.due } ?? true
        guard finished || moved else { throw SiriError.unsaved }
        widgetFeed.finish(open.id)
        await todoStore.finishSending(within: SiriData.sending)
        return .result(dialog: "Checked off \u{201C}\(open.title)\u{201D}.")
    }
}

extension Todo {
    fileprivate var spokenDue: String {
        switch due {
        case .day: dueDate(in: .current).map { " for " + EventForm.day($0) } ?? ""
        case .at(let time): " for " + EventForm.day(time) + " at " + EventForm.clock(time)
        case nil: ""
        }
    }
}
