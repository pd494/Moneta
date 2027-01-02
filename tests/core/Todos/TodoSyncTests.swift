import Foundation
import GRDB
import Testing

@testable import Moneta

@Suite(.serialized) struct TodoSyncTests {
    let file = FileManager.default.temporaryDirectory.appending(path: "moneta-test-\(UUID().uuidString)").path
    let database = LocalDatabase()

    init() {
        RecordServer.reset()
    }

    func phone(_ database: LocalDatabase? = nil) async throws -> Todos {
        let moneta = Moneta(backend: URL(string: "https://\(RecordServer.host)")!, sessionFile: file, database: database ?? self.database)
        try await moneta.backend.store("mt_user")
        return moneta.todos
    }

    func online<T>(_ work: () async throws -> T) async throws -> T {
        URLProtocol.registerClass(RecordServer.self)
        defer {
            URLProtocol.unregisterClass(RecordServer.self)
            try? FileManager.default.removeItem(atPath: file)
        }
        return try await work()
    }

    func titles(_ todos: Todos) async throws -> [String] { try await todos.everything().todos.map(\.title) }

    @Test func changesMadeOfflineShowAtOnceAndAreSentOnceInOrder() async throws {
        let todos = try await phone()
        let milk = Todo(title: "Milk"), eggs = Todo(title: "Eggs")
        try await todos.add(milk)
        try await todos.add(eggs)
        try await todos.edit(milk.id) { $0.title = "Oat milk" }
        try await todos.addList(name: "Home", id: "home")
        try await todos.move(eggs.id, to: "home")
        try await todos.complete(milk.id, in: newYork)
        #expect(RecordServer.requests.isEmpty)
        let again = try await phone()
        #expect(try await titles(again) == ["Oat milk", "Eggs"])
        #expect(try await again.everything().todos.map(\.listId) == ["inbox", "home"])
        #expect(try await again.everything().todos.first?.completedAt != nil)
        #expect(try await !again.saved)

        let synced = try await online { try await again.sync() }
        #expect(synced.refused.isEmpty)
        #expect(RecordServer.bodies["todo/" + milk.id]?["title"] == .string("Oat milk"))
        #expect(RecordServer.bodies["todo/" + eggs.id]?["listId"] == .string("home"))
        let sent = RecordServer.patchIDs
        #expect(Set(sent).count == sent.count)
        try await again.backend.store("mt_user")
        _ = try await online { try await again.sync() }
        #expect(RecordServer.patchIDs == sent)
        #expect(try await titles(again) == ["Oat milk", "Eggs"])
        #expect(try await again.saved)
    }

    @Test func aSyncAsksOnlyForWhatChangedSinceTheLastOne() async throws {
        RecordServer.put("todo/a", ["title": .string("A"), "listId": .string("inbox"), "orderKey": .string("1")])
        RecordServer.put("todo/b", ["title": .string("B"), "listId": .string("inbox"), "orderKey": .string("2")])
        let todos = try await phone()
        #expect(try await online { try await todos.sync() }.changed)
        #expect(try await titles(todos) == ["A", "B"])
        RecordServer.put("todo/a", nil)
        RecordServer.put("todo/b", ["title": .string("B2"), "listId": .string("inbox"), "orderKey": .string("2")])
        try await todos.backend.store("mt_user")
        #expect(try await online { try await todos.sync() }.changed)
        #expect(RecordServer.requests == ["GET 0", "GET 2"])
        #expect(try await titles(todos) == ["B2"])
    }

    @Test func aChangeWaitsOverADifferentFieldChangedElsewhere() async throws {
        RecordServer.put("todo/a", ["title": .string("A"), "listId": .string("inbox"), "orderKey": .string("1")])
        let todos = try await phone()
        _ = try await online { try await todos.sync() }
        try await todos.edit("a") { $0.notes = "Mine" }
        RecordServer.put("todo/a", ["title": .string("Theirs"), "listId": .string("inbox"), "orderKey": .string("1")])
        try await todos.backend.store("mt_user")
        #expect(try await online { try await todos.sync() }.changed)
        let todo = try #require(try await todos.everything().todos.first)
        #expect(todo.title == "Theirs" && todo.notes == "Mine")
    }

    func imported(_ title: String, _ fields: [String: JSON] = [:]) -> [String: JSON] {
        let link: JSON = ["provider": .string("github"), "ref": .string("example/app#82"), "url": .string("https://github.com/example/app/issues/82"), "title": .string("Fix sync"), "state": .string("open")]
        return ["title": .string(title), "listId": .string("inbox"), "orderKey": .string("1"), "source": link].merging(fields) { $1 }
    }

    @Test func aTodoThatOnlyMirrorsAnIssueGoesAwayAndTheOthersBecomePlainOnes() async throws {
        let link = "https://github.com/example/app/issues/82"
        RecordServer.put("todo/mirror", imported("Fix sync"))
        RecordServer.put("todo/planned", imported("Fix sync"))
        RecordServer.put("todo/dated", imported("Fix sync", ["due": ["day": .string("2030-01-07")]]))
        RecordServer.put("todo/noted", imported("Fix sync", ["notes": .string("Ask Sam")]))
        RecordServer.put("todo/renamed", imported("Fix sync first"))
        RecordServer.put("todo/done", imported("Fix sync", ["completedAt": .number(1)]))
        RecordServer.put("todo/parent", imported("Fix sync"))
        RecordServer.put("todo/step", ["title": .string("Step"), "listId": .string("inbox"), "orderKey": .string("2"), "parentId": .string("parent")])
        RecordServer.calendar = [
            "/v1/me": #"{"accounts":[{"id":"a1","kind":"google","email":"a@b.c","status":"active"},{"id":"g","kind":"github","email":"a","status":"active"}]}"#,
            "/v1/accounts/a1/token": #"{"accessToken":"records","expiresAt":32503680000000}"#,
            "/calendar/v3/users/me/settings/timezone": #"{"id":"timezone","value":"America/New_York"}"#,
            "/calendar/v3/users/me/calendarList": #"{"items":[{"id":"home","summary":"Home","accessRole":"owner"}]}"#,
            "/calendar/v3/calendars/home/events": #"{"items":[{"id":"b","start":{"date":"2030-01-07"},"end":{"date":"2030-01-08"},"extendedProperties":{"shared":{"monetaTodo":"planned","monetaBlock":"1"}}}]}"#,
        ]
        let todos = try await phone()
        _ = try await online { try await todos.sync() }
        let kept = try await todos.everything().todos
        #expect(Set(kept.map(\.id)) == ["planned", "dated", "noted", "renamed", "done", "parent", "step"])
        #expect(kept.allSatisfy { $0.source == nil })
        #expect(RecordServer.bodies["todo/mirror"] == nil)
        #expect(RecordServer.bodies["todo/planned"]?["notes"] == .string(link))
        #expect(RecordServer.bodies["todo/noted"]?["notes"] == .string("Ask Sam\n\(link)"))
        #expect(RecordServer.bodies["todo/noted"]?["source"] == .null)
    }

    @Test func aMirrorStaysWhileTheCalendarsCannotBeChecked() async throws {
        RecordServer.put("todo/mirror", imported("Fix sync"))
        let todos = try await phone()
        _ = try await online { try await todos.sync() }
        #expect(try await titles(todos) == ["Fix sync"])
    }

    @Test func aWaitingIssueUpdateIsDroppedAndTheRestOfTheChangeStays() async throws {
        let write = #"{"patches":[{"patchId":"p","kind":"todo","id":"a","set":{"completedAt":1}}],"effects":[{"setIssue":{"_0":{"provider":"github","ref":"a/b#1","url":"https://github.com/a/b/issues/1","title":"A","state":"closed"},"open":false}},{"unblock":{"_0":[]}}]}"#
        let kept = try await database.queue.write { db in
            try db.execute(sql: "INSERT INTO todoWrite (data) VALUES (?)", arguments: [Data(write.utf8)])
            try TodoCache.dropIssues(db)
            return try JSONDecoder().decode(TodoWrite.self, from: Data.fetchOne(db, sql: "SELECT data FROM todoWrite")!)
        }
        #expect(kept.patches.count == 1 && kept.effects.count == 1)
    }

    @Test func aRefusedChangeIsDroppedAndTheOthersAreSent() async throws {
        let todos = try await phone()
        let bad = Todo(title: "refuse me"), good = Todo(title: "Good")
        try await todos.add(bad)
        try await todos.add(good)
        try await todos.edit(bad.id) { $0.estimateMinutes = 5 }
        let synced = try await online { try await todos.sync() }
        #expect(synced.refused.count == 1)
        #expect(synced.changed)
        #expect(try await titles(todos) == ["Good"])
        #expect(RecordServer.bodies.keys.sorted() == ["todo/" + good.id])
    }

    @Test func aRefusedTitleIsTakenBackOnTheCalendar() async throws {
        let todos = try await phone()
        let milk = Todo(title: "Milk")
        try await todos.add(milk)
        _ = try await online { try await todos.sync() }
        try await todos.edit(milk.id) { $0.title = "refuse me" }
        var shown = try await todos.waitingBlocks
        #expect(shown.titles == [milk.id: "refuse me"])
        shown.undo(try await online { try await todos.sync() }.refusedBlocks)
        #expect(shown == BlockChanges())
    }

    @Test(arguments: [("mt_user.2", ["Milk"]), ("mt_other.1", [])]) func anExpiredSessionKeepsUnsentTodosForTheSamePerson(token: String, kept: [String]) async throws {
        let todos = try await phone()
        try await todos.backend.store("mt_user.1")
        try await todos.add(Todo(title: "Milk"))
        try await todos.backend.endSession("mt_user.1")
        try todos.clear()
        try await todos.backend.store(token)
        #expect(try await titles(todos) == kept)
        _ = try await online { try await todos.sync() }
        #expect(RecordServer.bodies.count == kept.count)
    }

    @Test func signingOutForgetsUnsentTodos() async throws {
        let todos = try await phone()
        try await todos.add(Todo(title: "Milk"))
        try await todos.backend.signOut()
        try await todos.add(Todo(title: "Late"))
        await todos.backend.finishSignOuts()
        try await todos.backend.store("mt_user")
        #expect(try await titles(todos).isEmpty)
    }

    @Test func clearedNotesAreSentAsEmptyText() async throws {
        let todos = try await phone()
        var todo = Todo(title: "Milk")
        todo.notes = "Whole"
        try await todos.add(todo)
        try await todos.edit(todo.id) { $0.notes = nil }
        try await todos.edit(todo.id) { _ in }
        _ = try await online { try await todos.sync() }
        #expect(RecordServer.bodies["todo/" + todo.id]?["notes"] == .string(""))
        #expect(try await todos.cache?.unsent().isEmpty == true)
    }

    @Test func anEditToATodoDeletedElsewhereLeavesNothingBehind() async throws {
        RecordServer.put("todo/a", ["title": .string("A"), "listId": .string("inbox"), "orderKey": .string("1")])
        let todos = try await phone()
        _ = try await online { try await todos.sync() }
        try await todos.edit("a") { $0.estimateMinutes = 5 }
        RecordServer.put("todo/a", nil)
        try await todos.backend.store("mt_user")
        _ = try await online { try await todos.sync() }
        #expect(try await titles(todos).isEmpty)
    }

    @Test func settingsAndCategoryLooksReachTheServer() async throws {
        let todos = try await phone()
        let look = CategoryLook(tone: "#6F63D9", emoji: "🏠")
        try await todos.addList(name: "Home", id: "home")
        try await todos.styleList("home", as: look)
        try await todos.saveSetting("todosByDate", "true")
        try await todos.saveSetting("todosByDate", "false")
        #expect(try await todos.settings() == ["todosByDate": "false"])
        #expect(try await todos.hasUnsent)
        #expect(try await online { try await todos.sync() }.refused.isEmpty)
        #expect(try await !todos.hasUnsent)
        #expect(RecordServer.bodies["setting/todosByDate"] == ["value": .string("false")])
        RecordServer.put("setting/todosByDate", ["value": .string("true")])
        try await todos.backend.store("mt_user")
        #expect(try await online { try await todos.sync() }.changed)
        #expect(try await todos.settings() == ["todosByDate": "true"])
        #expect(try await todos.everything().lists.first { $0.id == "home" }?.look == look)
    }

    @Test func theInboxCanHaveALook() async throws {
        let todos = try await phone()
        let look = CategoryLook(tone: "#6F63D9", emoji: "📥")
        try await todos.styleList("inbox", as: look)
        #expect(try await online { try await todos.sync() }.refused.isEmpty)
        let inbox = try #require(try await todos.everything().lists.first)
        #expect(inbox.name == "Inbox" && inbox.look == look)
    }

    @Test func renamingACategoryKeepsTheLookChangedElsewhere() async throws {
        let todos = try await phone()
        try await todos.addList(name: "Home", id: "home", look: CategoryLook(tone: "#111111"))
        _ = try await online { try await todos.sync() }
        try await todos.renameList("home", to: "House")
        RecordServer.put("list/home", ["name": .string("Home"), "orderKey": .string("1"), "look": ["tone": .string("#222222")]])
        try await todos.backend.store("mt_user")
        _ = try await online { try await todos.sync() }
        let list = try #require(try await todos.everything().lists.first { $0.id == "home" })
        #expect(list.name == "House" && list.look?.tone == "#222222")
    }

    @Test func aFailingServerKeepsTheChange() async throws {
        let todos = try await phone()
        try await todos.add(Todo(title: "Milk"))
        RecordServer.down = true
        await #expect(throws: HTTPError.self) { try await online { try await todos.sync() } }
        #expect(try await titles(todos) == ["Milk"])
        RecordServer.down = false
        try await todos.backend.store("mt_user")
        _ = try await online { try await todos.sync() }
        #expect(RecordServer.bodies.count == 1)
    }

    @Test func aFullServerKeepsTheChangeAndStillTakesDeletesAndSendsNews() async throws {
        let todos = try await phone()
        let old = Todo(title: "Old")
        try await todos.add(old)
        _ = try await online { try await todos.sync() }
        RecordServer.full = true
        try await todos.add(Todo(title: "Milk"))
        try await todos.delete(old.id)
        RecordServer.put("todo/a", ["title": .string("Theirs"), "listId": .string("inbox"), "orderKey": .string("1")])
        try await todos.backend.store("mt_user")
        let synced = try await online { try await todos.sync() }
        #expect(synced.refused.isEmpty)
        #expect(RecordServer.bodies.keys.sorted() == ["todo/a"])
        #expect(Set(try await titles(todos)) == ["Milk", "Theirs"])
        RecordServer.full = false
        try await todos.backend.store("mt_user")
        _ = try await online { try await todos.sync() }
        #expect(RecordServer.bodies.count == 2)
    }

    @Test func aServerThatStartedOverIsReadAgainFromTheBeginning() async throws {
        for id in ["a", "b", "c"] { RecordServer.put("todo/" + id, ["title": .string(id), "listId": .string("inbox"), "orderKey": .string(id)]) }
        let todos = try await phone()
        _ = try await online { try await todos.sync() }
        RecordServer.reset()
        RecordServer.put("todo/new", ["title": .string("New"), "listId": .string("inbox"), "orderKey": .string("1")])
        try await todos.backend.store("mt_user")
        #expect(try await online { try await todos.sync() }.changed)
        #expect(try await titles(todos) == ["New"])
    }

    @Test func blockUpdatesWaitOutAnHourOfServerErrorsAndDoNotBlockTheRest() async throws {
        let todos = try await phone()
        let milk = Todo(title: "Milk")
        try await todos.add(milk)
        try await todos.complete(milk.id, in: newYork)
        RecordServer.calendarStatus = 500
        for _ in 0..<6 {
            try await todos.backend.store("mt_user")
            #expect(try await online { try await todos.sync() }.refused.isEmpty)
        }
        #expect(RecordServer.bodies["todo/" + milk.id]?["completedAt"] != nil)
        let cache = try #require(todos.cache)
        let (id, unsent) = try #require(try await cache.unsent().first)
        var write = unsent
        write.failingSince = .now - 7200
        try await cache.update(id, to: write)
        try await todos.backend.store("mt_user")
        #expect(try await online { try await todos.sync() }.refused.count == 1)
        #expect(try await cache.unsent().isEmpty)
    }

    @Test func theInboxStartsFirstAndCanBeRenamedAndMoved() async throws {
        let todos = try await phone()
        try await todos.addList(name: "Home", id: "home")
        try await todos.renameList(Todo.inbox, to: "Someday")
        try await todos.add(Todo(title: "Milk"))
        #expect(try await todos.everything().lists.map(\.name) == ["Someday", "Home"])
        await #expect(throws: HTTPError.self) { try await todos.renameList(Todo.inbox, to: " ") }
        await #expect(throws: HTTPError.self) { try await todos.dissolveList(Todo.inbox) }
        #expect(try await todos.everything().todos.map(\.listId) == [Todo.inbox])
        #expect(try await online { try await todos.sync() }.refused.isEmpty)
        try await todos.reorderList(Todo.inbox, after: "home")
        #expect(try await todos.everything().lists.map(\.name) == ["Home", "Someday"])
        try await todos.reorderList(Todo.inbox, after: nil)
        try await todos.addList(name: "Work", id: "work")
        #expect(try await todos.everything().lists.map(\.name) == ["Someday", "Home", "Work"])
        try await todos.reorderList("work", after: Todo.inbox)
        #expect(try await todos.everything().lists.map(\.name) == ["Someday", "Work", "Home"])
    }

    @Test func aTodoWhoseListIsGoneShowsInTheInbox() async throws {
        let todos = try await phone()
        RecordServer.put("todo/a", ["title": .string("A"), "listId": .string("gone"), "orderKey": .string("1")])
        _ = try await online { try await todos.sync() }
        #expect(try await todos.everything().todos.map(\.listId) == [Todo.inbox])
    }

    @Test func aTodoDeletedElsewhereBeforeTheFirstFullSyncGoesAway() async throws {
        let todos = try await phone()
        _ = try await online { try await todos.sync() }
        try await todos.add(Todo(title: "Milk"))
        let cache = try #require(todos.cache)
        let (id, write) = try #require(try await cache.unsent().first)
        try await cache.update(id, to: TodoWrite(patches: [], effects: []), saved: write.patches)
        #expect(try await titles(todos) == ["Milk"])
        try await todos.backend.store("mt_user")
        _ = try await online { try await todos.sync() }
        #expect(try await titles(todos).isEmpty)
    }
}

final class RecordServer: URLProtocol {
    static let host = "records.moneta.example.com"
    nonisolated(unsafe) static var bodies: [String: [String: JSON]] = [:]
    nonisolated(unsafe) static var seqs: [String: Int] = [:]
    nonisolated(unsafe) static var patchIDs: [String] = []
    nonisolated(unsafe) static var requests: [String] = []
    nonisolated(unsafe) static var down = false
    nonisolated(unsafe) static var full = false
    nonisolated(unsafe) static var calendarStatus = 404
    nonisolated(unsafe) static var calendar: [String: String] = [:]

    static func reset() {
        (bodies, seqs, patchIDs, requests, down, full, calendarStatus, calendar) = ([:], [:], [], [], false, false, 404, [:])
    }

    static func put(_ key: String, _ body: [String: JSON]?) {
        bodies[key] = body
        seqs[key] = (seqs.values.max() ?? 0) + 1
    }

    static func answer(_ request: URLRequest) throws -> (Int, String) {
        guard request.url!.path().hasPrefix("/v1/records") else { return calendar[request.url!.path()].map { (200, $0) } ?? (calendarStatus, "") }
        if down { return (503, "") }
        guard request.httpMethod == "POST" else {
            let since = Int(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "since" }?.value ?? "") ?? 0
            requests.append("GET \(since)")
            let changed = seqs.filter { $0.value > since && (since > 0 || bodies[$0.key] != nil) }.sorted { $0.value < $1.value }
            let records = changed.map { key, seq -> JSON in
                let parts = key.split(separator: "/").map { JSON.string(String($0)) }
                return ["kind": parts[0], "id": parts[1], "body": .object(bodies[key] ?? [:]), "seq": .number(Double(seq)), "deletedAt": bodies[key] == nil ? .number(1) : .null]
            }
            return (200, try text(["seq": .number(Double(seqs.values.max() ?? 0)), "records": .array(records), "more": .bool(false)] as JSON))
        }
        let sent = try JSONDecoder().decode(JSON.self, from: sentData(of: request))
        guard case .array(let patches)? = sent["patches"] else { return (400, "") }
        if patches.contains(where: { $0["set"]?["title"] == .string("refuse me") }) { return (400, #"{"error":"no"}"#) }
        if full, patches.contains(where: { $0["delete"] == nil }) { return (507, #"{"error":"storage limit reached"}"#) }
        for patch in patches {
            patchIDs.append(patch["patchId"]!.string!)
            let key = patch["kind"]!.string! + "/" + patch["id"]!.string!
            if seqs[key] != nil, bodies[key] == nil { continue }
            guard case .object(let fields)? = patch["set"] else { put(key, nil); continue }
            put(key, (bodies[key] ?? [:]).merging(fields) { $1 })
        }
        return (200, "{}")
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == host || request.value(forHTTPHeaderField: "Authorization") == "Bearer records" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, body) = (try? Self.answer(request)) ?? (500, "")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
