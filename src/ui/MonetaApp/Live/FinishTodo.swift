import AppIntents

struct FinishTodo: LiveActivityIntent {
    static let title: LocalizedStringResource = "Complete the to-do"
    static let isDiscoverable = false
    @MainActor static var finish: (@MainActor (_ todo: String, _ event: String) async -> Void)?

    @Parameter(title: "To-do") var todo: String
    @Parameter(title: "Event") var event: String

    init() {}

    init(_ todo: String, of event: String) {
        self.todo = todo
        self.event = event
    }

    @MainActor func perform() async throws -> some IntentResult {
        await Self.finish?(todo, event)
        return .result()
    }
}
