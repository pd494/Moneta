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

    func properties(_ id: String, in calendar: String = testCalendar) async throws -> [String: String] {
        try await google.event(id, in: calendar)["extendedProperties"].flatMap { ($0 as? Object)?["shared"] as? [String: String] } ?? [:]
    }

    func found(_ key: String, _ value: String, in calendar: String = testCalendar) async throws -> [String] {
        let query = "?sharedExtendedProperty=\(segment("\(key)=\(value)"))&showDeleted=false"
        return try await google.items(google.eventPath(in: calendar) + query).compactMap { $0["id"] as? String }.sorted()
    }

    func isCancelled(_ id: String, in calendar: String = testCalendar) async throws -> Bool {
        value(try await google.event(id, in: calendar), "status") == "cancelled"
    }

    func makeTodo(_ undo: Undo, _ title: String, estimate: Int? = nil, list: String = "inbox") async throws -> Todo {
        var todo = Todo(title: title, listId: list)
        todo.estimateMinutes = estimate
        return try await keep(undo, todo)
    }

    func keep(_ undo: Undo, _ todo: Todo) async throws -> Todo {
        let added = try await moneta.todos.add(todo)
        let moneta = moneta
        await undo.add { try? await moneta.todos.delete(added.id) }
        return added
    }

    func block(_ undo: Undo, _ todo: Todo, _ configure: (inout EventEdit) -> Void) async throws -> Event {
        let event = try await moneta.timeBlocking.block(todo, in: testCalendar, edit(configure))
        await track(undo, event.id)
        return event
    }

    func track(_ undo: Undo, _ id: String) async {
        let google = google
        let path = google.eventPath(id) + "?sendUpdates=none"
        await undo.add { _ = try? await google.call("DELETE", path) }
    }

    @Test func aTodoBlockIsATimedEventWithTheEstimateOrThirtyMinutesAndTheSharedLink() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e 日本語 block", estimate: 45)
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 10:07", la) }
            let stored = try await google.event(event.id)
            #expect(value(stored, "summary") == todo.title)
            #expect(value(stored, "start", "dateTime") == "2036-05-06T10:07:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2036-05-06T10:52:00-07:00")
            #expect(try await properties(event.id) == ["monetaTodo": todo.id, "monetaBlock": "1"])
            #expect(try await moneta.timeBlocking.blocks(of: [todo]).map(\.id) == [event.id])

            let unestimated = try await makeTodo(undo, "Moneta e2e no estimate")
            let short = try await block(undo, unestimated) { $0.start = at("2036-05-06 23:45", la) }
            #expect(value(try await google.event(short.id), "end", "dateTime") == "2036-05-07T00:15:00-07:00")
        }
    }

    @Test func anAllDayBlockIsOneDayWhateverTheEstimate() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e all day", estimate: 1440)
            let event = try await block(undo, todo) {
                $0.start = at("2036-03-09 15:30", ny)
                $0.startZone = TimeZone(identifier: ny)
                $0.allDay = true
            }
            let stored = try await google.event(event.id)
            #expect(value(stored, "start", "date") == "2036-03-09")
            #expect(value(stored, "end", "date") == "2036-03-10")
        }
    }

    @Test func schedulingATodoThatHasABlockMovesTheBlockAndNeverMakesASecond() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e reschedule", estimate: 45)
            let first = try await block(undo, todo) { $0.start = at("2036-05-06 10:07", la) }

            _ = try await block(undo, todo) {
                $0.start = at("2036-05-10 00:00", la)
                $0.startZone = TimeZone(identifier: la)
                $0.allDay = true
            }
            let day = try await google.event(first.id)
            #expect(value(day, "start", "date") == "2036-05-10")
            #expect(value(day, "end", "date") == "2036-05-11")

            let timed = try await block(undo, todo) {
                $0.start = at("2036-05-12 08:00", la)
                $0.allDay = false
            }
            #expect(timed.id == first.id)
            let stored = try await google.event(first.id)
            #expect(value(stored, "start", "dateTime") == "2036-05-12T08:00:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2036-05-12T08:45:00-07:00")
            #expect(try await found("monetaTodo", todo.id) == [first.id])
        }
    }

    @Test func theLinkSurvivesAMoveToAnotherCalendarAndSchedulingMovesTheBlockBetweenCalendars() async throws {
        try await scoped { undo in
            let other = try #require(try await moneta.calendars.list().first { $0.primary == true }?.id)
            let todo = try await makeTodo(undo, "Moneta e2e calendar move")
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 09:00", la) }
            let google = google
            await undo.add { _ = try? await google.call("DELETE", google.eventPath(event.id, in: other) + "?sendUpdates=none") }

            _ = try await moneta.events.edit(event.id, in: testCalendar, edit { $0.calendar = other })
            #expect(try await properties(event.id, in: other) == ["monetaTodo": todo.id, "monetaBlock": "1"])
            #expect(try await moneta.timeBlocking.blocks(of: [todo]).map(\.calendar) == [other])

            let back = try await block(undo, todo) { $0.start = at("2036-05-07 09:00", la) }
            #expect(back.id == event.id)
            #expect(try await found("monetaTodo", todo.id) == [event.id])
            #expect(try await found("monetaTodo", todo.id, in: other) == [])

            try await moneta.todos.delete(todo.id)
            #expect(try await isCancelled(event.id))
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

            _ = try await moneta.todos.edit(todo.id) {
                $0.title = "Moneta e2e after"
                $0.estimateMinutes = 90
            }
            var stored = try await google.event(event.id)
            #expect(value(stored, "summary") == "Moneta e2e after")
            #expect(value(stored, "start", "dateTime") == "2036-05-06T10:07:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2036-05-06T11:37:00-07:00")

            _ = try await moneta.todos.edit(todo.id) { $0.estimateMinutes = nil }
            stored = try await google.event(event.id)
            #expect(value(stored, "end", "dateTime") == "2036-05-06T10:37:00-07:00")

            _ = try await moneta.todos.edit(allDay.id) {
                $0.title = "Moneta e2e day after"
                $0.estimateMinutes = 120
            }
            let day = try await google.event(dayEvent.id)
            #expect(value(day, "summary") == "Moneta e2e day after")
            #expect(value(day, "end", "date") == "2036-05-07")
        }
    }

    @Test func unschedulingDeletesTheBlockOfTheTodoAndNoOthers() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e unschedule")
            let other = try await makeTodo(undo, "Moneta e2e unschedule other")
            let first = try await block(undo, todo) { $0.start = at("2036-05-06 09:00", la) }
            let kept = try await block(undo, other) { $0.start = at("2036-05-06 09:00", la) }

            try await moneta.timeBlocking.unblock([todo])
            #expect(try await isCancelled(first.id))
            #expect(try await !isCancelled(kept.id))
            #expect(try await moneta.todos.todo(todo.id).title == todo.title)
        }
    }

    @Test func deletingATodoDeletesItsBlockAndItsSubtodosBlocks() async throws {
        try await scoped { undo in
            let parent = try await makeTodo(undo, "Moneta e2e parent")
            var child = Todo(title: "Moneta e2e child", listId: parent.listId)
            child.parentId = parent.id
            child = try await moneta.todos.add(child)
            let one = try await block(undo, parent) { $0.start = at("2036-05-06 09:00", la) }
            let two = try await block(undo, child) { $0.start = at("2036-05-06 11:00", la) }

            try await moneta.todos.delete(parent.id)
            #expect(try await isCancelled(one.id))
            #expect(try await isCancelled(two.id))
            await rejects(404) { try await moneta.todos.todo(parent.id) }
            await rejects(404) { try await moneta.todos.todo(child.id) }
        }
    }

    @Test func deletingAListDeletesTheBlocksOfItsTodosOnly() async throws {
        try await scoped { undo in
            let list = try await moneta.todos.addList(name: "e2e\(UUID().uuidString.prefix(8))")
            let moneta = moneta
            await undo.add { try? await moneta.todos.deleteList(list.id) }
            let first = try await makeTodo(undo, "Moneta e2e in list", list: list.id)
            let second = try await makeTodo(undo, "Moneta e2e also in list", list: list.id)
            let outside = try await makeTodo(undo, "Moneta e2e outside list")
            let one = try await block(undo, first) { $0.start = at("2036-05-06 09:00", la) }
            let two = try await block(undo, second) { $0.start = at("2036-05-06 11:00", la) }
            let kept = try await block(undo, outside) { $0.start = at("2036-05-06 13:00", la) }

            try await moneta.todos.deleteList(list.id)
            #expect(try await isCancelled(one.id))
            #expect(try await isCancelled(two.id))
            #expect(try await !isCancelled(kept.id))
        }
    }

    @Test func doneKeepsTheBlockAndMarksItAndUndoneClearsTheMark() async throws {
        try await scoped { undo in
            let todo = try await makeTodo(undo, "Moneta e2e done", estimate: 30)
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 09:00", la) }

            _ = try await moneta.todos.complete(todo.id, in: .current)
            #expect(value(try await google.event(event.id), "status") == "confirmed")
            #expect(try await properties(event.id) == ["monetaTodo": todo.id, "monetaBlock": "1", "monetaDone": "true"])
            #expect(try await moneta.events.event(event.id, in: testCalendar).done)

            _ = try await moneta.todos.edit(todo.id) { $0.completedAt = nil }
            #expect(try await properties(event.id) == ["monetaTodo": todo.id, "monetaBlock": "1"])
        }
    }

    @Test func doneOnARepeatingTodoMarksTheBlockOfTheOccurrenceAndSchedulingAgainClearsTheMark() async throws {
        try await scoped { undo in
            var repeating = Todo(title: "Moneta e2e repeating")
            repeating.repeat = Repeat(rule: "FREQ=DAILY")
            repeating.due = day(Calendar.current.startOfDay(for: .now))
            let todo = try await keep(undo, repeating)
            let event = try await block(undo, todo) { $0.start = at("2036-05-06 09:00", la) }

            let done = try await moneta.todos.complete(todo.id, in: .current)
            #expect(done.completedAt == nil)
            #expect(try await properties(event.id)["monetaDone"] == "true")

            let next = try await block(undo, done) { $0.start = at("2036-05-07 09:00", la) }
            #expect(next.id == event.id)
            #expect(try await properties(event.id) == ["monetaTodo": todo.id, "monetaBlock": "1"])
        }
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
            let shown = try await moneta.issues.issue(issue.reference)
            let first = try await moneta.timeBlocking.block(try await moneta.todos.importIssue(shown), in: testCalendar, edit { $0.start = at("2036-06-10 14:03", la) })
            await track(undo, first.id)
            let todoID = try #require(try await properties(first.id)["monetaTodo"])
            let moneta = moneta
            await undo.add { try? await moneta.todos.delete(todoID) }
            #expect(value(try await google.event(first.id), "summary") == issue.title)
            let todo = try await moneta.todos.todo(todoID)
            #expect(todo.title == issue.title)
            #expect(todo.source?.ref == shown.id)
            #expect(todo.source?.url == shown.url.absoluteString)

            let second = try await moneta.timeBlocking.block(try await moneta.todos.importIssue(shown), in: testCalendar, edit { $0.start = at("2036-06-11 09:00", la) })
            #expect(second.id == first.id)
            #expect(try await moneta.todos.all(in: "inbox").filter { $0.source?.ref == shown.id }.count == 1)
        }
    }

    @Test func closingAndReopeningAnIssueMarksItsTodoDoneAndUndoneAndTheOtherWayRound() async throws {
        let token = try await mint("github")
        let issue = try await gitHubIssue(token, "sync")
        func state() async throws -> String? { try await hub(token, "GET", issue.path).object["state"] as? String }

        try await scoped { undo in
            await undo.add { _ = try? await hub(token, "PATCH", issue.path, ["state": "closed"]) }
            let todo = try await linked(undo, try await moneta.issues.issue(issue.reference))
            let event = try await block(undo, todo) { $0.start = at("2036-06-10 16:00", la) }

            _ = try await moneta.todos.setIssue(issue.reference, open: false)
            #expect(try await moneta.todos.todo(todo.id).completedAt != nil)
            #expect(try await moneta.todos.todo(todo.id).source?.state == "closed")
            #expect(try await properties(event.id)["monetaDone"] == "true")
            #expect(value(try await google.event(event.id), "status") == "confirmed")

            _ = try await moneta.todos.setIssue(issue.reference, open: true)
            #expect(try await state() == "open")
            #expect(try await moneta.todos.todo(todo.id).completedAt == nil)
            #expect(try await moneta.todos.todo(todo.id).source?.state == "open")
            #expect(try await properties(event.id)["monetaDone"] == nil)

            _ = try await moneta.todos.complete(todo.id, in: .current)
            #expect(try await state() == "closed")
            #expect(try await moneta.todos.todo(todo.id).source?.state == "closed")
            #expect(try await properties(event.id)["monetaDone"] == "true")

            _ = try await moneta.todos.edit(todo.id) { $0.completedAt = nil }
            #expect(try await state() == "open")
            #expect(try await properties(event.id)["monetaDone"] == nil)
        }
        #expect(try await state() == "closed")
    }

    @Test func aMissingGitHubIssueAnswers404AndStillLetsItsTodoBeDone() async throws {
        try await scoped { undo in
            var todo = Todo(title: "Moneta e2e missing issue")
            todo.source = IssueSource(
                provider: "github", ref: "\(repo)#999999999", url: "https://github.com/\(repo)/issues/999999999", title: todo.title, state: "open")
            todo = try await keep(undo, todo)
            let done = try await moneta.todos.complete(todo.id, in: .current)
            #expect(done.completedAt != nil)
            #expect(try await moneta.todos.todo(todo.id).completedAt != nil)
        }
    }

    @Test func aDeletedLinearIssueStillLetsItsTodoBeDone() async throws {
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

        try await scoped { undo in
            await undo.add { _ = try? await graph(token, "mutation($id: String!) { issueDelete(id: $id) { success } }", ["id": uuid]) }
            let todo = try await linked(undo, try await moneta.issues.issue(.linear(identifier: identifier)))
            let event = try await block(undo, todo) { $0.start = at("2036-06-12 08:30", la) }
            _ = try await graph(token, "mutation($id: String!) { issueDelete(id: $id) { success } }", ["id": uuid])

            let done = try await moneta.todos.complete(todo.id, in: .current)
            #expect(done.completedAt != nil)
            #expect(try await properties(event.id)["monetaDone"] == "true")
        }
    }
}
