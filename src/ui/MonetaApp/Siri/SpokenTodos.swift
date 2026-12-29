import AppIntents
import CoreSpotlight
import GeoToolbox
import Moneta

@available(iOS 27, *)
@AppEnum(schema: .reminders.listType)
enum SpokenListKind: String {
    case standard

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.standard: "Category"]
}

@available(iOS 27, *)
@AppEntity(schema: .reminders.list)
struct SpokenList {
    static let defaultQuery = SpokenListQuery()

    let id: String
    var name: String
    var type: SpokenListKind

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ category: Category) {
        id = category.id
        name = category.name
        type = .standard
    }
}

@available(iOS 27, *)
struct SpokenListQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [SpokenList] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor func entities(matching text: String) async throws -> [SpokenList] {
        try await suggestedEntities().filter { $0.name.localizedStandardContains(text) }
    }

    @MainActor func suggestedEntities() async throws -> [SpokenList] {
        try await SiriData.read()
        return todoStore.lists.map(SpokenList.init)
    }
}

@available(iOS 27, *)
@AppEntity(schema: .reminders.section)
struct SpokenSection {
    static let defaultQuery = SpokenSectionQuery()

    let id: String
    var name: String
    var list: SpokenList

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

@available(iOS 27, *)
struct SpokenSectionQuery: EntityStringQuery {
    func entities(matching text: String) async throws -> [SpokenSection] { [] }
    func entities(for identifiers: [String]) async throws -> [SpokenSection] { [] }
}

@available(iOS 27, *)
@AppEnum(schema: .reminders.locationTriggerEvent)
enum SpokenArrival: String {
    case arrive, depart

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.arrive: "Arrive", .depart: "Leave"]
}

@available(iOS 27, *)
@AppEntity(schema: .reminders.locationTrigger)
struct SpokenTrigger {
    static let defaultQuery = SpokenTriggerQuery()

    let id: String
    var place: PlaceDescriptor
    var event: SpokenArrival

    var displayRepresentation: DisplayRepresentation { "Place" }
}

@available(iOS 27, *)
struct SpokenTriggerQuery: EntityStringQuery {
    func entities(matching text: String) async throws -> [SpokenTrigger] { [] }
    func entities(for identifiers: [String]) async throws -> [SpokenTrigger] { [] }
}

@available(iOS 27, *)
@AppEntity(schema: .reminders.reminder)
struct SpokenTodo: IndexedEntity {
    static let defaultQuery = SpokenTodoQuery()

    let id: String
    var title: String
    var note: AttributedString?
    var tags: Set<String>
    var urls: [URL]
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var isCompleted: Bool
    var isFlagged: Bool?
    var creationDate: Date?
    var completionDate: Date?
    var list: SpokenList
    var locationTrigger: SpokenTrigger?

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(list.name)") }

    @MainActor init(_ todo: Todo) {
        id = todo.id
        title = todo.title
        note = todo.notes.map { AttributedString($0) }
        tags = []
        urls = todo.issue.map { [$0.url] } ?? []
        dueDate = todo.due?.spoken(in: .current)
        recurrence = todo.repeat?.spoken(in: .current)
        isCompleted = todoStore.isDone(todo)
        isFlagged = todo.priority == .high
        creationDate = nil
        completionDate = todo.completedAt
        list = SpokenList(todoStore.category(of: todo))
        locationTrigger = nil
    }
}

@available(iOS 27, *)
struct SpokenTodoQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [SpokenTodo] {
        try await SiriData.read()
        return todoStore.todos.filter { identifiers.contains($0.id) }.map(SpokenTodo.init)
    }

    @MainActor func entities(matching text: String) async throws -> [SpokenTodo] {
        try await suggestedEntities().filter { $0.title.localizedStandardContains(text) }
    }

    @MainActor func suggestedEntities() async throws -> [SpokenTodo] {
        try await SiriData.read()
        return todoStore.openTodos.map(SpokenTodo.init)
    }
}

@available(iOS 27, *)
@AppIntent(schema: .reminders.createReminder)
struct CreateSpokenTodo {
    var title: String
    var list: SpokenList?
    var note: AttributedString?
    var isFlagged: Bool?
    var images: [IntentFile]
    var tags: Set<String>
    var urls: [URL]
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var locationTrigger: SpokenTrigger?
    var section: SpokenSection?

    @MainActor func perform() async throws -> some ReturnsValue<SpokenTodo> {
        guard locationTrigger == nil else { throw SiriError.noPlaces }
        try await SiriData.read()
        let known = list.flatMap { list in todoStore.lists.first { $0.id == list.id } }
        var todo = Todo(title: title, listId: known.map(todoStore.home) ?? Todo.inbox)
        let notes = [note.map { String($0.characters) }].compactMap(\.self) + urls.map(\.absoluteString)
        if !notes.isEmpty { todo.notes = notes.joined(separator: "\n") }
        todo.due = dueDate.flatMap { Due($0, in: .current) }
        todo.repeat = try recurrence.map(SiriData.repeating)
        if isFlagged == true { todo.priority = .high }
        todoStore.add(todo)
        await SiriData.sendTodos()
        guard let saved = todoStore.todos.first(where: { $0.id == todo.id }) else { throw SiriError.unsaved }
        return .result(value: SpokenTodo(saved))
    }
}

@available(iOS 27, *)
@AppIntent(schema: .reminders.updateReminder)
struct UpdateSpokenTodo {
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    var target: SpokenTodo
    var title: String?
    var note: AttributedString?
    var tags: Set<String>?
    var urls: [URL]?
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var isCompleted: Bool?
    var isFlagged: Bool?
    var list: SpokenList?
    var locationTrigger: SpokenTrigger?

    @MainActor func perform() async throws -> some ReturnsValue<SpokenTodo> {
        guard locationTrigger == nil else { throw SiriError.noPlaces }
        try await SiriData.read()
        guard let old = todoStore.todos.first(where: { $0.id == target.id }) else { throw SiriError.gone }
        var new = old
        if let title, !title.allSatisfy(\.isWhitespace) { new.title = title }
        if let note { new.notes = String(note.characters) }
        if let due = dueDate.flatMap({ Due($0, in: .current) }) { new.due = due }
        if let recurrence { new.repeat = try SiriData.repeating(recurrence) }
        if let isFlagged, isFlagged != (old.priority == .high) { new.priority = isFlagged ? .high : nil }
        if let list, let category = todoStore.lists.first(where: { $0.id == list.id }) { new.move(to: todoStore.home(category)) }
        if new.title != old.title || new.notes != old.notes || new.due != old.due || new.repeat != old.repeat || new.priority != old.priority || new.listId != old.listId {
            todoStore.change(old, to: new, steps: todoStore.steps(of: old).map { TodoForm.Step(id: $0.id, title: $0.title) })
        }
        if let isCompleted, isCompleted != todoStore.isDone(old) {
            if isCompleted { try await SiriData.checkOff(old.id) } else { todoStore.toggle(old) }
        }
        await SiriData.sendTodos()
        guard let saved = todoStore.todos.first(where: { $0.id == old.id }) else { throw SiriError.gone }
        guard isCompleted != nil || (saved.title, saved.notes, saved.listId) == (new.title, new.notes, new.listId) && (saved.due, saved.repeat) == (new.due, new.repeat) else { throw SiriError.unsaved }
        return .result(value: SpokenTodo(saved))
    }
}

@available(iOS 27, *)
@AppIntent(schema: .reminders.deleteReminders)
struct DeleteSpokenTodos: DeleteIntent {
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    var entities: [SpokenTodo]

    @MainActor func perform() async throws -> some IntentResult {
        try await SiriData.read()
        let ids = Set(entities.map(\.id))
        for todo in todoStore.todos.filter({ ids.contains($0.id) }) { todoStore.delete(todo) }
        await SiriData.sendTodos()
        guard !todoStore.todos.contains(where: { ids.contains($0.id) }) else { throw SiriError.unsaved }
        return .result()
    }
}
