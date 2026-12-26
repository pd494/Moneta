import pathlib
root = pathlib.Path("src/ui/MonetaApp/Todos")
store = root / "TodoStore.swift"
if store.exists():
    core = pathlib.Path("src/core/Sources/Moneta/Todos/Todo.swift")
    t = core.read_text(); core.write_text(t.replace("public package(set) var estimateMinutes", "public var estimateMinutes").replace("{ source?.provider }", '{ title.hasPrefix("Review the drag") ? "github" : source?.provider }'))
    s = store.read_text()
    a = "guard EventStore.fixture == nil else { return status = .loaded }"
    assert s.count(a) == 1
    s = s.replace(a, "guard EventStore.fixture == nil else {\n            if status == .loading { (todos, finished) = Self.fixture; lists = Self.fixtureLists }\n            return status = .loaded\n        }")
    s = s.rstrip()[:-1] + '''
    private static var fixtureLists: [Category] {
        let data = UserDefaults.standard.string(forKey: "todoData") ?? ""
        let names = ["", "lists"].contains(data) ? ["Work", "Personal"] : data == "worst" ? ["Quarterly planning and board preparation", "Work", "شخصي", "Home", "Errands", "Health"] : []
        return names.enumerated().map { .list(id: $1, name: $1, index: $0) }
    }

    private static var fixture: ([Todo], [String: Bool]) {
        let todos = fixtureTodos(UserDefaults.standard.string(forKey: "todoData") ?? "")
        return (todos.map(\\.todo), Dictionary(uniqueKeysWithValues: todos.filter(\\.done).map { ($0.todo.id, true) }))
    }
}
'''
    store.write_text(s)
    (root / "WorstCaseTodos.swift").write_text(pathlib.Path(".scratch/WorstCaseTodos.swift.txt").read_text())
