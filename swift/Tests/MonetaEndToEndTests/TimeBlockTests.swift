import Foundation
import Testing

@testable import Moneta

actor Undo {
    var steps: [@Sendable () async -> Void] = []

    func add(_ step: @escaping @Sendable () async -> Void) { steps.append(step) }

    func run() async {
        for step in steps.reversed() { await step() }
    }
}

@Suite(.enabled(if: hasSession), .serialized)
struct TimeBlockTests {
    let google: Google
    let la = "America/Los_Angeles"
    let ny = "America/New_York"
    let repo = "pd494/moneta-e2e"
    var moneta: Moneta { google.moneta }

    init() async throws {
        google = try await Google()
    }

    func scoped(_ body: (Undo) async throws -> Void) async throws {
        let undo = Undo()
        do {
            try await body(undo)
        } catch {
            await undo.run()
            throw error
        }
        await undo.run()
    }

    func path(_ id: String? = nil, in calendar: String = testCalendar) -> String {
        "calendars/\(moneta.segment(calendar))/events" + (id.map { "/\(moneta.segment($0))" } ?? "")
    }

    func raw(_ id: String, in calendar: String = testCalendar, zone: String? = nil) async throws -> Object {
        try await google.get(path(id, in: calendar) + (zone.map { "?timeZone=\(moneta.segment($0))" } ?? ""))
    }

    func properties(_ id: String, in calendar: String = testCalendar) async throws -> [String: String] {
        try await raw(id, in: calendar)["extendedProperties"].flatMap { ($0 as? Object)?["shared"] as? [String: String] } ?? [:]
    }

    func stable(_ id: String) async throws -> NSDictionary {
        var object = try await raw(id)
        for key in ["etag", "updated", "sequence"] { object[key] = nil }
        return NSDictionary(dictionary: object)
    }

    func found(_ key: String, _ value: String, in calendar: String = testCalendar) async throws -> [String] {
        let query = "?sharedExtendedProperty=\(moneta.segment("\(key)=\(value)"))&showDeleted=false"
        return try await google.items(path(in: calendar) + query).compactMap { $0["id"] as? String }.sorted()
    }

    func isCancelled(_ id: String, in calendar: String = testCalendar) async throws -> Bool {
        value(try await raw(id, in: calendar), "status") == "cancelled"
    }

    func otherCalendar(_ undo: Undo) async throws -> String {
        let id = try await moneta.createCalendar(name: "Moneta e2e block \(UUID().uuidString.prefix(8))", description: nil, timeZone: nil).id
        let moneta = moneta
        await undo.add { try? await moneta.deleteCalendar(id) }
        return id
    }

    func makeTodo(_ undo: Undo, _ title: String, estimate: Int? = nil, list: String = "inbox") async throws -> Todo {
        var todo = Todo(title: title, listId: list)
        todo.estimateMinutes = estimate
        return try await keep(undo, todo)
    }

    func keep(_ undo: Undo, _ todo: Todo) async throws -> Todo {
        let added = try await moneta.addTodo(todo)
        let moneta = moneta
        await undo.add { try? await moneta.deleteTodo(added.id) }
        return added
    }

    func block(_ undo: Undo, _ todo: Todo, _ configure: (inout EventEdit) -> Void) async throws -> Event {
        let event = try await moneta.block(todo, in: testCalendar, edit(configure))
        await track(undo, event.id)
        return event
    }

    func track(_ undo: Undo, _ id: String) async {
        let google = google
        let path = path(id) + "?sendUpdates=none"
        await undo.add { _ = try? await google.call("DELETE", path) }
    }

    @Test func aTodoBlockIsATimedEventWithTheEstimateAndTheSharedLink() async throws {
        try await scoped { undo in
            let title = "Moneta e2e 日本語 🌍 café \(String(repeating: "long ", count: 40))"
            let todo = try await makeTodo(undo, title, estimate: 45)
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 10:07", la) }
            let stored = try await raw(event.id)
            #expect(value(stored, "summary") == title)
            #expect(value(stored, "start", "dateTime") == "2036-05-06T10:07:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2036-05-06T10:52:00-07:00")
            #expect(value(stored, "start", "timeZone") == la)
            #expect(try await properties(event.id) == ["monetaTodo": todo.id])
            #expect((stored["extendedProperties"] as? Object)?["private"] == nil)
            #expect(try await found("monetaTodo", todo.id) == [event.id])
            #expect(try await moneta.blocks(todo).map(\.id) == [event.id])
        }
    }

    @Test func withoutAnEstimateTheBlockIsThirtyMinutes() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e no estimate")
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 23:45", la) }
            let stored = try await raw(event.id)
            #expect(value(stored, "start", "dateTime") == "2036-05-06T23:45:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2036-05-07T00:15:00-07:00")
        }
    }

    @Test(arguments: [(2036, 5, 6), (2036, 3, 9), (2036, 11, 2)])
    func anAllDayBlockIsOneDayWhateverTheEstimate(day: (Int, Int, Int)) async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e all day", estimate: 1440)
            let text = String(format: "%04d-%02d-%02d", day.0, day.1, day.2)
            let next = Calendar.gregorian(TimeZone(identifier: ny)!).adding(days: 1, to: at(text, ny)).formatted(
                Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: ny)!).year().month().day())
            let event = try await block(undo, todo) {
                $0.start = at(text + " 15:30", ny)
                $0.startZone = TimeZone(identifier: ny)
                $0.allDay = true
            }
            let stored = try await raw(event.id)
            #expect(value(stored, "start", "date") == text)
            #expect(value(stored, "end", "date") == next)
            #expect(value(stored, "start", "dateTime") == nil)
        }
    }

    @Test func aBlockKeepsItsZoneAndItsLengthAcrossDST() async throws {
        try await scoped { undo in
            let tokyo = try await makeTodo(undo, "Moneta e2e tokyo", estimate: 90)
            let event = try await block(undo, tokyo) {
                $0.start = at("2036-05-06 09:00", "Asia/Tokyo")
                $0.startZone = TimeZone(identifier: "Asia/Tokyo")
            }
            let stored = try await raw(event.id, zone: "Asia/Tokyo")
            #expect(value(stored, "start", "timeZone") == "Asia/Tokyo")
            #expect(value(stored, "start", "dateTime") == "2036-05-06T09:00:00+09:00")
            #expect(value(stored, "end", "dateTime") == "2036-05-06T10:30:00+09:00")

            let spring = try await makeTodo(undo, "Moneta e2e spring", estimate: 60)
            let crossing = try await block(undo, spring) {
                $0.start = at("2036-03-09 01:30", ny)
                $0.startZone = TimeZone(identifier: ny)
            }
            let crossed = try await raw(crossing.id, zone: ny)
            #expect(value(crossed, "start", "dateTime") == "2036-03-09T01:30:00-05:00")
            #expect(value(crossed, "end", "dateTime") == "2036-03-09T03:30:00-04:00")
        }
    }

    @Test func draggingTheBlockMovesTheTodosTimeAndMovingBackLeavesGoogleUnchanged() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e drag", estimate: 45)
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 10:07", la) }
            let before = try await stable(event.id)

            _ = try await moneta.editEvent(event.id, in: testCalendar, edit { $0.start = at("2036-05-09 15:00", la) })
            let moved = try await raw(event.id)
            #expect(value(moved, "start", "dateTime") == "2036-05-09T15:00:00-07:00")
            #expect(value(moved, "end", "dateTime") == "2036-05-09T15:45:00-07:00")
            #expect(try await properties(event.id) == ["monetaTodo": todo.id])
            let shown = try await moneta.blocks(todo)
            #expect(shown.map(\.id) == [event.id])
            #expect(shown[0].start.instant(in: TimeZone(identifier: la)!) == at("2036-05-09 15:00", la))

            _ = try await moneta.editEvent(event.id, in: testCalendar, edit { $0.start = at("2036-05-06 10:07", la) })
            let after = try await stable(event.id)
            #expect(after.isEqual(before), "\(before) -> \(after)")
        }
    }

    @Test func schedulingATodoThatHasABlockMovesTheBlockAndNeverMakesASecond() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e reschedule", estimate: 45)
            let first = try await block(undo, todo) { $0.start = at("2036-05-06 10:07", la) }

            let second = try await block(undo, todo) { $0.start = at("2036-05-09 15:00", la) }
            #expect(second.id == first.id)
            let moved = try await raw(first.id)
            #expect(value(moved, "start", "dateTime") == "2036-05-09T15:00:00-07:00")
            #expect(value(moved, "end", "dateTime") == "2036-05-09T15:45:00-07:00")
            #expect(try await found("monetaTodo", todo.id) == [first.id])

            _ = try await block(undo, todo) {
                $0.start = at("2036-05-10 00:00", la)
                $0.startZone = TimeZone(identifier: la)
                $0.allDay = true
            }
            let day = try await raw(first.id)
            #expect(value(day, "start", "date") == "2036-05-10")
            #expect(value(day, "end", "date") == "2036-05-11")
            #expect(value(day, "start", "dateTime") == nil)

            _ = try await block(undo, todo) {
                $0.start = at("2036-05-12 08:00", la)
                $0.allDay = false
            }
            let timed = try await raw(first.id)
            #expect(value(timed, "start", "dateTime") == "2036-05-12T08:00:00-07:00")
            #expect(value(timed, "end", "dateTime") == "2036-05-12T08:45:00-07:00")
            #expect(value(timed, "start", "date") == nil)
            #expect(try await found("monetaTodo", todo.id) == [first.id])
        }
    }

    @Test func theLinkSurvivesAMoveToAnotherCalendarAndSchedulingMovesTheBlockBetweenCalendars() async throws {
        try await scoped { undo in
            let other = try await otherCalendar(undo)
            let todo = try await makeTodo(undo, "Moneta e2e calendar move")
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 09:00", la) }

            _ = try await moneta.editEvent(event.id, in: testCalendar, edit { $0.calendar = other })
            #expect(try await properties(event.id, in: other) == ["monetaTodo": todo.id])
            #expect(try await found("monetaTodo", todo.id, in: other) == [event.id])
            #expect(try await found("monetaTodo", todo.id) == [])
            let shown = try await moneta.blocks(todo)
            #expect(shown.map(\.id) == [event.id])
            #expect(shown.first?.calendar == other)

            let back = try await block(undo, todo) { $0.start = at("2036-05-07 09:00", la) }
            #expect(back.id == event.id)
            #expect(try await properties(event.id) == ["monetaTodo": todo.id])
            #expect(value(try await raw(event.id), "start", "dateTime") == "2036-05-07T09:00:00-07:00")
            #expect(try await found("monetaTodo", todo.id, in: other) == [])

            let away = try await moneta.block(todo, in: other, edit { $0.start = at("2036-05-08 09:30", la) })
            #expect(away.id == event.id)
            #expect(try await found("monetaTodo", todo.id, in: other) == [event.id])
            #expect(try await found("monetaTodo", todo.id) == [])

            try await moneta.deleteTodo(todo.id)
            #expect(try await isCancelled(event.id, in: other))
        }
    }

    @Test func renamingATodoRenamesItsBlockAndANewEstimateResizesItKeepingTheStart() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e before", estimate: 30)
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 10:07", la) }
            let allDay = try await makeTodo(undo, "Moneta e2e day before", estimate: 30)
            let dayEvent = try await block(undo, allDay) {
                $0.start = at("2036-05-06 00:00", la)
                $0.startZone = TimeZone(identifier: la)
                $0.allDay = true
            }

            _ = try await moneta.editTodo(todo.id) { $0.title = "Moneta e2e 日本語 after" }
            var stored = try await raw(event.id)
            #expect(value(stored, "summary") == "Moneta e2e 日本語 after")
            #expect(value(stored, "end", "dateTime") == "2036-05-06T10:37:00-07:00")

            _ = try await moneta.editTodo(todo.id) { $0.estimateMinutes = 90 }
            stored = try await raw(event.id)
            #expect(value(stored, "start", "dateTime") == "2036-05-06T10:07:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2036-05-06T11:37:00-07:00")
            #expect(value(stored, "summary") == "Moneta e2e 日本語 after")

            _ = try await moneta.editTodo(todo.id) { $0.estimateMinutes = nil }
            stored = try await raw(event.id)
            #expect(value(stored, "start", "dateTime") == "2036-05-06T10:07:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2036-05-06T10:37:00-07:00")

            _ = try await moneta.editTodo(allDay.id) {
                $0.title = "Moneta e2e day after"
                $0.estimateMinutes = 120
            }
            let day = try await raw(dayEvent.id)
            #expect(value(day, "summary") == "Moneta e2e day after")
            #expect(value(day, "start", "date") == "2036-05-06")
            #expect(value(day, "end", "date") == "2036-05-07")
            #expect(try await properties(dayEvent.id) == ["monetaTodo": allDay.id])
        }
    }

    @Test func unschedulingDeletesTheBlockOfTheTodoAndNoOthers() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e unschedule")
            let other = try await makeTodo(undo, "Moneta e2e unschedule other")
            let first = try await block(undo, todo) { $0.start = at("2036-05-06 09:00", la) }
            let kept = try await block(undo, other) { $0.start = at("2036-05-06 09:00", la) }
            #expect(try await found("monetaTodo", todo.id) == [first.id])

            try await moneta.unblock(todo)
            #expect(try await isCancelled(first.id))
            #expect(try await !isCancelled(kept.id))
            #expect(try await found("monetaTodo", todo.id) == [])
            #expect(try await moneta.blocks(todo).isEmpty)
            #expect(try await moneta.todo(todo.id).title == todo.title)
        }
    }

    @Test func deletingATodoDeletesItsBlockAndItsSubtodosBlocks() async throws {
        try await scoped { undo in
            let parent = try await makeTodo(undo, "Moneta e2e parent")
            var child = Todo(title: "Moneta e2e child", listId: parent.listId)
            child.parentId = parent.id
            child = try await moneta.addTodo(child)
            let one = try await block(undo, parent) { $0.start = at("2036-05-06 09:00", la) }
            let two = try await block(undo, child) { $0.start = at("2036-05-06 11:00", la) }

            try await moneta.deleteTodo(parent.id)
            #expect(try await isCancelled(one.id))
            #expect(try await isCancelled(two.id))
            await rejects(404) { try await moneta.todo(parent.id) }
            await rejects(404) { try await moneta.todo(child.id) }
        }
    }

    @Test func deletingAListDeletesTheBlocksOfItsTodos() async throws {
        try await scoped { undo in
            let list = try await moneta.addTodoList(name: "e2e\(UUID().uuidString.prefix(8))")
            let moneta = moneta
            await undo.add { try? await moneta.deleteTodoList(list.id) }
            let todo = try await makeTodo(undo, "Moneta e2e in list", list: list.id)
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 09:00", la) }

            try await moneta.deleteTodoList(list.id)
            #expect(try await isCancelled(event.id))
        }
    }

    @Test func doneKeepsTheBlockAndMarksItAndUndoneClearsTheMark() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e done", estimate: 30)
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 09:00", la) }
            #expect(try await !moneta.event(event.id, in: testCalendar).done)

            _ = try await moneta.completeTodo(todo.id)
            let stored = try await raw(event.id)
            #expect(value(stored, "status") == "confirmed")
            #expect(try await properties(event.id) == ["monetaTodo": todo.id, "monetaDone": "true"])
            #expect(try await moneta.event(event.id, in: testCalendar).done)
            let later = try await block(undo, try await moneta.todo(todo.id)) { $0.start = at("2036-05-07 09:00", la) }
            #expect(later.id == event.id)
            #expect(try await properties(event.id) == ["monetaTodo": todo.id, "monetaDone": "true"])

            _ = try await moneta.editTodo(todo.id) { $0.completedAt = nil }
            #expect(try await properties(event.id) == ["monetaTodo": todo.id])
            #expect(try await !moneta.event(event.id, in: testCalendar).done)
        }
    }

    @Test func doneOnARepeatingTodoMarksTheBlockOfTheOccurrenceAndSchedulingAgainClearsTheMark() async throws {
        try await scoped { undo in
            var repeating = Todo(title: "Moneta e2e repeating")
            repeating.repeat = Repeat(rule: "FREQ=DAILY")
            repeating.due = .day(Calendar.current.startOfDay(for: .now))
            let todo = try await keep(undo, repeating)
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 09:00", la) }

            let done = try await moneta.completeTodo(todo.id)
            #expect(done.completedAt == nil)
            #expect(try await properties(event.id) == ["monetaTodo": todo.id, "monetaDone": "true"])
            #expect(try await moneta.event(event.id, in: testCalendar).done)

            let next = try await block(undo, done) { $0.start = at("2036-05-07 09:00", la) }
            #expect(next.id == event.id)
            #expect(try await properties(event.id) == ["monetaTodo": todo.id])
            #expect(try await found("monetaTodo", todo.id) == [event.id])
        }
    }

    func hub(_ token: String, _ method: String, _ path: String, _ body: Object? = nil) async throws -> (status: Int, object: Object) {
        let text = try body.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }
        return try await request(method, URL(string: "https://api.github.com/" + path)!, bearer: token, body: text)
    }

    func graph(_ token: String, _ query: String, _ variables: Object = [:]) async throws -> Object {
        let body = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let reply = try await request(
            "POST", URL(string: "https://api.linear.app/graphql")!, bearer: token, body: String(decoding: body, as: UTF8.self)
        ).object
        try #require(reply["errors"] == nil, "Linear answered \(reply["errors"] ?? "")")
        return try #require(reply["data"] as? Object)
    }

    func gitHubIssue(_ token: String, _ label: String) async throws -> (reference: Moneta::Issue.Reference, path: String, node: String, title: String) {
        let title = "Moneta e2e \(Int(Date.now.timeIntervalSince1970)) \(label) 日本語"
        let me = try #require(try await hub(token, "GET", "user").object["login"] as? String)
        let created = try await hub(token, "POST", "repos/\(repo)/issues", ["title": title, "assignees": [me]]).object
        let number = try #require(created["number"] as? Int)
        return (.github(repo: repo, number: number), "repos/\(repo)/issues/\(number)", try #require(created["node_id"] as? String), title)
    }

    func linked(_ undo: Undo, _ issue: Moneta::Issue) async throws -> Todo {
        var todo = Todo(title: issue.title)
        todo.source = IssueSource(
            provider: issue.kind == .linearIssue ? "linear" : "github", ref: issue.id, url: issue.url.absoluteString, title: issue.title, state: "open")
        return try await keep(undo, todo)
    }

    @Test func anIssueIsScheduledAsItsTodoAndHasOneBlockWithTheTodosLink() async throws {
        let token = try await mint("github")
        let issue = try await gitHubIssue(token, "schedule")
        try await scoped { undo in
            await undo.add { _ = try? await hub(token, "PATCH", issue.path, ["state": "closed"]) }
            let shown = try await moneta.issue(issue.reference)
            let first = try await moneta.block(try await moneta.importIssue(shown), in: testCalendar, edit { $0.start = at("2036-06-10 14:03", la) })
            await track(undo, first.id)

            let stored = try await raw(first.id)
            #expect(value(stored, "summary") == issue.title)
            #expect(value(stored, "end", "dateTime") == "2036-06-10T14:33:00-07:00")
            let todoID = try #require(try await properties(first.id)["monetaTodo"])
            #expect(try await properties(first.id).keys.sorted() == ["monetaTodo"])
            let moneta = moneta
            await undo.add { try? await moneta.deleteTodo(todoID) }
            let todo = try await moneta.todo(todoID)
            #expect(todo.title == issue.title)
            #expect(todo.source?.ref == shown.id)
            #expect(todo.source?.url == shown.url.absoluteString)

            let second = try await moneta.block(try await moneta.importIssue(shown), in: testCalendar, edit { $0.start = at("2036-06-11 09:00", la) })
            #expect(second.id == first.id)
            #expect(try await found("monetaTodo", todoID) == [first.id])
            #expect(value(try await raw(first.id), "start", "dateTime") == "2036-06-11T09:00:00-07:00")
            var tracked = 0
            for entry in try await moneta.todos(in: "inbox") where entry.source?.ref == shown.id { tracked += 1 }
            #expect(tracked == 1)

            let blocks = try await moneta.blocks(todo)
            #expect(blocks.map(\.id) == [first.id])
            try await moneta.deleteTodo(todoID)
            #expect(try await isCancelled(first.id))
        }
    }

    @Test func closingAndReopeningAnIssueMarksItsTodoDoneAndUndoneAndTheOtherWayRound() async throws {
        let token = try await mint("github")
        let issue = try await gitHubIssue(token, "sync")
        func state() async throws -> String? { try await hub(token, "GET", issue.path).object["state"] as? String }

        try await scoped { undo in
            await undo.add { _ = try? await hub(token, "PATCH", issue.path, ["state": "closed"]) }
            let todo = try await linked(undo, try await moneta.issue(issue.reference))
            let event = try await block(undo, todo) { $0.start = at("2036-06-10 16:00", la) }

            _ = try await moneta.issue(issue.reference, open: false)
            #expect(try await moneta.todo(todo.id).completedAt != nil)
            #expect(try await moneta.todo(todo.id).source?.state == "closed")
            #expect(try await properties(event.id)["monetaDone"] == "true")
            #expect(value(try await raw(event.id), "status") == "confirmed")

            _ = try await moneta.issue(issue.reference, open: true)
            #expect(try await state() == "open")
            #expect(try await moneta.todo(todo.id).completedAt == nil)
            #expect(try await moneta.todo(todo.id).source?.state == "open")
            #expect(try await properties(event.id)["monetaDone"] == nil)

            _ = try await moneta.completeTodo(todo.id)
            #expect(try await state() == "closed")
            #expect(try await moneta.todo(todo.id).source?.state == "closed")
            #expect(try await properties(event.id)["monetaDone"] == "true")

            _ = try await moneta.editTodo(todo.id) { $0.completedAt = nil }
            #expect(try await state() == "open")
            #expect(try await properties(event.id)["monetaDone"] == nil)
        }
        #expect(try await state() == "closed")
    }

    @Test func aDeletedGitHubIssueStillLetsItsTodoBeDoneAndUndone() async throws {
        let token = try await mint("github")
        let issue = try await gitHubIssue(token, "deleted")
        try await scoped { undo in
            let todo = try await linked(undo, try await moneta.issue(issue.reference))
            let event = try await block(undo, todo) { $0.start = at("2036-06-10 16:00", la) }
            _ = try await hub(
                token, "POST", "graphql",
                ["query": "mutation($id: ID!) { deleteIssue(input: {issueId: $id}) { clientMutationId } }", "variables": ["id": issue.node]])
            #expect(try await hub(token, "GET", issue.path).status == 410)

            let done = try await moneta.completeTodo(todo.id)
            #expect(done.completedAt != nil)
            #expect(try await moneta.todo(todo.id).completedAt != nil)
            #expect(try await properties(event.id)["monetaDone"] == "true")

            let undone = try await moneta.editTodo(todo.id) { $0.completedAt = nil }
            #expect(undone.completedAt == nil)
            #expect(try await properties(event.id)["monetaDone"] == nil)
        }
    }

    @Test func aMissingGitHubIssueAnswers404AndStillLetsItsTodoBeDone() async throws {
        try await scoped { undo in
            var todo = Todo(title: "Moneta e2e missing issue")
            todo.source = IssueSource(
                provider: "github", ref: "\(repo)#999999999", url: "https://github.com/\(repo)/issues/999999999", title: todo.title, state: "open")
            todo = try await keep(undo, todo)
            let done = try await moneta.completeTodo(todo.id)
            #expect(done.completedAt != nil)
            #expect(try await moneta.todo(todo.id).completedAt != nil)
        }
    }

    @Test func aLinearIssueFollowsItsTodoAndADeletedOneStillLetsItBeDone() async throws {
        let token = try await mint("linear")
        let title = "Moneta e2e \(Int(Date.now.timeIntervalSince1970)) linear block"
        let team = try #require(
            ((try await graph(token, #"{ teams(filter: {key: {eq: "MON"}}) { nodes { id } } }"#)["teams"] as? Object)?["nodes"] as? [Object])?.first?["id"] as? String)
        let create = try await graph(
            token, "mutation($input: IssueCreateInput!) { issueCreate(input: $input) { issue { id identifier } } }",
            ["input": ["teamId": team, "title": title]])
        let created = try #require((create["issueCreate"] as? Object)?["issue"] as? Object)
        let uuid = try #require(created["id"] as? String)
        let identifier = try #require(created["identifier"] as? String)
        func stateType() async throws -> String? {
            let read = try await graph(token, "query($id: String!) { issue(id: $id) { state { type } } }", ["id": uuid])
            return ((read["issue"] as? Object)?["state"] as? Object)?["type"] as? String
        }

        try await scoped { undo in
            await undo.add { _ = try? await graph(token, "mutation($id: String!) { issueDelete(id: $id) { success } }", ["id": uuid]) }
            let reference = Issue.Reference.linear(identifier: identifier)
            let todo = try await linked(undo, try await moneta.issue(reference))
            let event = try await block(undo, todo) { $0.start = at("2036-06-12 08:30", la) }

            _ = try await moneta.issue(reference, open: false)
            #expect(try await stateType() == "completed")
            #expect(try await moneta.todo(todo.id).completedAt != nil)
            #expect(try await properties(event.id)["monetaDone"] == "true")

            _ = try await moneta.issue(reference, open: true)
            #expect(try await stateType() == "unstarted")
            #expect(try await moneta.todo(todo.id).completedAt == nil)
            #expect(try await properties(event.id)["monetaDone"] == nil)

            _ = try await moneta.completeTodo(todo.id)
            #expect(try await stateType() == "completed")
            _ = try await moneta.editTodo(todo.id) { $0.completedAt = nil }
            #expect(try await stateType() == "unstarted")
            #expect(try await properties(event.id)["monetaDone"] == nil)

            _ = try await graph(token, "mutation($id: String!) { issueDelete(id: $id) { success } }", ["id": uuid])
            let done = try await moneta.completeTodo(todo.id)
            #expect(done.completedAt != nil)
            #expect(try await moneta.todo(todo.id).completedAt != nil)
            #expect(try await properties(event.id)["monetaDone"] == "true")
        }
    }
}
