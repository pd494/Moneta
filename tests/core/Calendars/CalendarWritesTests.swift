import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, #"{"id":"work","summary":"Work","accessRole":"owner"}"#)
private let home = try! decode(CalendarListEntry.self, #"{"id":"home","summary":"Home","accessRole":"writer"}"#)

@MainActor private final class Server {
    var synced = LoadedCalendars()
    var failure: ((String) -> (any Error)?) = { _ in nil }
    var retryDelay = Duration.seconds(3600)
    var gate: AsyncStream<Void>?
    var sent: [String] = []
    var results: [String] = []
    var database: LocalDatabase
    var writes: CalendarWrites!

    init(_ database: LocalDatabase = LocalDatabase()) throws {
        self.database = database
        synced.add(.calendars([work, home]))
        let events = [
            #"{"id":"one","summary":"Lunch","start":\#(timed("2027-01-04 12:00")),"end":\#(timed("2027-01-04 13:00"))}"#,
            #"{"id":"s","summary":"Standup","start":\#(timed("2027-01-04 09:00")),"end":\#(timed("2027-01-04 09:30")),"recurrence":["RRULE:FREQ=DAILY"]}"#,
        ]
        synced.add(.events(try events.map { json in
            var event = try decode(Event.self, json)
            event.calendar = "work"
            return event
        }, calendar: "work"))
        restart()
    }

    func restart() {
        writes = CalendarWrites(database, retryDelay: retryDelay) { [unowned self] write in
            let name = write.change.added.last?.summary ?? "delete"
            sent.append(name)
            if let gate { for await _ in gate {} }
            if let error = failure(name) { throw error }
        } done: { [unowned self] write, error in
            results.append((error == nil ? "saved " : "failed ") + (write.change.added.last?.summary ?? "delete"))
        }
    }

    var shown: LoadedCalendars {
        var shown = synced
        for change in writes.changes { shown.apply(change) }
        return shown
    }

    func occurrence(_ day: String) throws -> Event {
        let occurrences = Occurrences(shown.events.filter { $0.id != "one" }, zone: newYork)
        return occurrences.event(try #require(occurrences.occurrences(in: DateInterval(start: at(day, newYork), duration: 86_400)).first))
    }

    @discardableResult func rename(_ event: Event, to title: String, scope: Scope = .this, id: String? = nil) throws -> Int {
        var edit = EventEdit()
        edit.id = id
        edit.title = title
        let change = try shown.editing(event, scope: scope, edit, zone: newYork)
        return writes.add(EventWrite(.edit(event.id, calendar: "work", scope: scope, edit), change: change))
    }

    func one() throws -> Event { try #require(shown.events.first { $0.id == "one" }) }

    @discardableResult func delete(heldFor delay: Duration? = nil) throws -> Int {
        let change = try shown.deleting(one(), scope: .this, zone: newYork)
        return writes.add(EventWrite(.delete("one", calendar: "work", scope: .this, notify: .none), change: change), heldFor: delay)
    }

    func settle() async {
        for _ in 0..<200 { await Task.yield() }
    }
}

private func offline(_ name: String) -> (any Error)? { URLError(.notConnectedToInternet) }

@MainActor @Suite struct CalendarWritesTests {
    @Test(arguments: [false, true]) func laterChangesToASplitWaitForItAndFailWithIt(fails: Bool) async throws {
        let server = try Server()
        let gate = AsyncStream<Void>.makeStream()
        server.gate = gate.stream
        server.failure = { fails && $0 == "Planning" ? HTTPError(400, "no") : nil }
        try server.rename(server.occurrence("2027-01-06"), to: "Planning", scope: .following, id: "tail")
        await server.settle()
        server.gate = nil
        try server.rename(server.occurrence("2027-01-07"), to: "Renamed")
        try server.rename(server.one(), to: "Dinner")
        await server.settle()
        #expect(server.sent == ["Planning", "Dinner"])
        gate.continuation.finish()
        await server.settle()
        #expect(try server.one().summary == "Dinner")
        #expect(try server.occurrence("2027-01-07").summary == (fails ? "Standup" : "Renamed"))
        #expect(server.results == (fails ? ["saved Dinner", "failed Planning"] : ["saved Dinner", "saved Planning", "saved Renamed"]))
    }

    @Test func anOfflineChangeStaysThroughARestartAndIsSentOnceInOrder() async throws {
        let server = try Server()
        server.failure = offline
        try server.rename(server.one(), to: "Dinner")
        try server.rename(server.one(), to: "Supper")
        await server.settle()
        #expect(server.sent == ["Dinner"])
        #expect(server.results.isEmpty)
        server.restart()
        #expect(try server.one().summary == "Supper")
        server.failure = { _ in nil }
        server.sent = []
        server.writes.resume()
        await server.settle()
        #expect(server.sent == ["Dinner", "Supper"])
        server.restart()
        server.writes.resume()
        await server.settle()
        #expect(server.sent == ["Dinner", "Supper"])
        #expect(try server.one().summary == "Supper")
        let nothingNew = Events.Arrival.changes([], deleted: [], calendar: "work", account: nil)
        #expect(!server.writes.confirm(server.writes.sent, by: nothingNew))
        #expect(server.writes.confirm(server.writes.sent, by: nothingNew))
        server.restart()
        #expect(server.writes.changes.isEmpty)
    }

    @Test func signingOutWaitsForAChangeThatIsBeingSent() async throws {
        let server = try Server()
        let gate = AsyncStream<Void>.makeStream()
        server.gate = gate.stream
        try server.rename(server.one(), to: "Dinner")
        await server.settle()
        await server.writes.finishSending(within: .milliseconds(100))
        #expect(server.results.isEmpty)
        gate.continuation.finish()
        await server.writes.finishSending(within: .seconds(5))
        #expect(server.results == ["saved Dinner"])
    }

    @Test func aCancelledWaitEndsAtOnce() async throws {
        let server = try Server()
        let gate = AsyncStream<Void>.makeStream()
        server.gate = gate.stream
        try server.rename(server.one(), to: "Dinner")
        await server.settle()
        let started = ContinuousClock.now
        let wait = Task { await server.writes.finishSending(within: .seconds(5)) }
        wait.cancel()
        await wait.value
        #expect(ContinuousClock.now - started < .seconds(2))
        gate.continuation.finish()
        await server.settle()
    }

    @Test func aRefusedChangeIsUndoneForGood() async throws {
        let server = try Server()
        server.failure = { _ in HTTPError(403, "no") }
        try server.rename(server.one(), to: "Dinner")
        await server.settle()
        #expect(server.results == ["failed Dinner"])
        server.restart()
        #expect(try server.one().summary == "Lunch")
    }

    @Test func aServerThatKeepsFailingGetsFiveTries() async throws {
        let server = try Server()
        server.retryDelay = .milliseconds(1)
        server.restart()
        server.failure = { _ in HTTPError(503, "down") }
        try server.rename(server.one(), to: "Dinner")
        while server.results.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        #expect(server.sent.count == 5)
        #expect(server.writes.changes.isEmpty)
    }

    @Test func aRefreshDoesNotRushAServerThatIsFailing() async throws {
        let server = try Server()
        server.failure = { _ in HTTPError(503, "down") }
        try server.rename(server.one(), to: "Dinner")
        await server.settle()
        server.writes.resume()
        await server.settle()
        #expect(server.sent.count == 1)
    }

    @Test func beingOfflineNeverUsesUpTheTries() async throws {
        let server = try Server()
        server.failure = offline
        try server.rename(server.one(), to: "Dinner")
        for _ in 0..<8 {
            await server.settle()
            server.writes.resume()
        }
        await server.settle()
        server.failure = { _ in HTTPError(503, "down") }
        server.writes.resume()
        await server.settle()
        #expect(server.results.isEmpty)
        #expect(try server.one().summary == "Dinner")
    }

    @Test func takingBackADeleteKeepsLaterChangesToTheSeries() async throws {
        let server = try Server()
        let change = try server.shown.deleting(server.occurrence("2027-01-05"), scope: .this, zone: newYork)
        let id = server.writes.add(
            EventWrite(.delete("s", calendar: "work", scope: .this, notify: .none), change: change), heldFor: .seconds(3600))
        try server.rename(server.occurrence("2027-01-07"), to: "Renamed")
        #expect(server.writes.withdraw(id))
        await server.settle()
        #expect(server.sent == ["Renamed"])
        #expect(try server.occurrence("2027-01-05").summary == "Standup")
        #expect(try server.occurrence("2027-01-07").summary == "Renamed")
    }

    @Test func aHeldDeleteCanBeTakenBackUntilItIsReleased() async throws {
        let server = try Server()
        let first = try server.delete(heldFor: .seconds(3600))
        await server.settle()
        #expect(!server.shown.events.contains { $0.id == "one" })
        #expect(server.writes.withdraw(first))
        #expect(try server.one().summary == "Lunch")
        let second = try server.delete(heldFor: .seconds(3600))
        server.writes.releaseHeld()
        await server.settle()
        #expect(server.sent == ["delete"])
        #expect(!server.writes.withdraw(second))
    }

    @Test func anUnsentDeleteStaysDeletedAfterTheAppIsReopened() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "moneta-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "moneta.sqlite")
        let server = try Server(LocalDatabase(at: file))
        server.failure = offline
        try server.delete(heldFor: .seconds(3600))
        try await server.database.queue.write { _ in }
        #expect(server.sent.isEmpty)
        server.database = LocalDatabase(at: file)
        server.restart()
        #expect(!server.shown.events.contains { $0.id == "one" })
        server.writes.resume()
        await server.settle()
        #expect(server.sent == ["delete"])
        #expect(!server.shown.events.contains { $0.id == "one" })
    }

    @Test func aHeldDeleteIsSentWhenItsTimeIsUp() async throws {
        let server = try Server()
        try server.delete(heldFor: .milliseconds(20))
        while server.results.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(server.results == ["saved delete"])
    }

    @Test(arguments: [("ann", 1), ("ben", 0)]) func anExpiredSessionKeepsUnsentChangesForTheSamePerson(next: String, kept: Int) async throws {
        let server = try Server()
        try server.database.open(for: "ann", launching: true)
        server.failure = { _ in Backend.signedOut }
        try server.rename(server.one(), to: "Dinner")
        await server.settle()
        #expect(server.results.isEmpty)
        server.writes.stop()
        #expect(server.writes.changes.isEmpty)
        try server.database.open(for: next, launching: false)
        server.failure = { _ in nil }
        server.writes.reload()
        await server.settle()
        #expect(server.sent == Array(repeating: "Dinner", count: 1 + kept))
        #expect(server.results == Array(repeating: "saved Dinner", count: kept))
    }

    @Test func signingOutForgetsUnsentChanges() async throws {
        let server = try Server()
        server.failure = offline
        try server.rename(server.one(), to: "Dinner")
        await server.settle()
        try server.database.clear()
        server.writes.stop()
        server.writes.reload()
        #expect(server.writes.changes.isEmpty)
    }

    @Test func aSentChangeShowsUntilEveryCalendarItTouchesHasSynced() async throws {
        let server = try Server()
        var edit = EventEdit()
        edit.calendar = "home"
        let moved = try server.shown.editing(server.one(), scope: .this, edit, zone: newYork)
        server.writes.add(EventWrite(.edit("one", calendar: "work", scope: .this, edit), change: moved))
        await server.settle()
        let sent = server.writes.sent
        try server.rename(server.occurrence("2027-01-05"), to: "Later")
        await server.settle()
        #expect(!server.writes.confirm(sent, by: .changes([], deleted: ["one"], calendar: "work", account: nil)))
        #expect(server.writes.changes.count == 2)
        #expect(try server.writes.confirm(sent, by: .changes([server.one()], deleted: [], calendar: "home", account: nil)))
        #expect(server.writes.changes.map { $0.added.map(\.summary) } == [["Later"]])
    }

    @Test func aSplitSeriesStaysWholeUntilBothHalvesHaveSynced() async throws {
        let server = try Server()
        try server.rename(server.occurrence("2027-01-06"), to: "Planning", scope: .following, id: "tail")
        await server.settle()
        let earlier = try #require(server.shown.events.first { $0.id == "s" }), tail = try #require(server.shown.events.first { $0.id == "tail" })
        func arrive(_ events: [Event]) -> Bool {
            let arrival = Events.Arrival.changes(events, deleted: [], calendar: "work", account: nil)
            server.synced.add(arrival)
            return server.writes.confirm(server.writes.sent, by: arrival)
        }
        #expect(!arrive([earlier]))
        #expect(try server.occurrence("2027-01-07").summary == "Planning")
        #expect(arrive([earlier, tail]))
        #expect(server.writes.changes.isEmpty)
        #expect(try server.occurrence("2027-01-07").summary == "Planning")
    }

    @Test func aSavedChangeStaysWhileTheServerIsStillCatchingUp() async throws {
        let server = try Server()
        try server.rename(server.one(), to: "Dinner")
        await server.settle()
        let nothingNew = Events.Arrival.changes([], deleted: [], calendar: "work", account: nil)
        for _ in 0..<3 { #expect(!server.writes.confirm(server.writes.sent, by: nothingNew)) }
        #expect(try server.one().summary == "Dinner")
        #expect(!server.writes.confirm(server.writes.sent, by: nothingNew, at: .now + 60))
        #expect(server.writes.confirm(server.writes.sent, by: nothingNew, at: .now + 60))
    }

    @Test func aSyncedMoveOfOneDayIsNotUndoneByAnOlderChangeToTheSeries() async throws {
        let server = try Server()
        try server.rename(server.occurrence("2027-01-06"), to: "Once")
        try server.rename(server.occurrence("2027-01-05"), to: "Every", scope: .all)
        try server.rename(server.occurrence("2027-01-06"), to: "Moved")
        await server.settle()
        let moved = try server.occurrence("2027-01-06")
        let arrival = Events.Arrival.changes([moved], deleted: [], calendar: "work", account: nil)
        server.synced.add(arrival)
        #expect(server.writes.confirm(server.writes.sent, by: arrival))
        #expect(try server.occurrence("2027-01-06").summary == "Moved")
    }

    @Test func aSyncedChangeToTheWholeSeriesTakesOlderChangesToItsDaysWithIt() async throws {
        let server = try Server()
        try server.rename(server.occurrence("2027-01-06"), to: "Once")
        try server.rename(server.occurrence("2027-01-07"), to: "Twice")
        await server.settle()
        let twice = try server.occurrence("2027-01-07")
        #expect(server.writes.confirm(server.writes.sent, by: .changes([twice], deleted: [], calendar: "work", account: nil)))
        #expect(server.writes.changes.map { $0.added.map(\.summary) } == [["Once"]])
        try server.rename(server.occurrence("2027-01-05"), to: "Every", scope: .all)
        await server.settle()
        let series = try #require(server.shown.events.first { $0.id == "s" })
        #expect(server.writes.confirm(server.writes.sent, by: .changes([series], deleted: [], calendar: "work", account: nil)))
        #expect(server.writes.changes.isEmpty)
    }

    @Test func aSentChangeToACalendarThatIsGoneIsForgotten() async throws {
        let server = try Server()
        try server.rename(server.one(), to: "Dinner")
        await server.settle()
        #expect(!server.writes.confirm(server.writes.sent, by: .calendars([work, home])))
        #expect(server.writes.confirm(server.writes.sent, by: .calendars([home])))
        #expect(server.writes.changes.isEmpty)
    }

    @Test func everyFieldOfAStoredChangeSurvives() throws {
        var edit = EventEdit()
        edit.id = "new"
        edit.title = "Plan"
        edit.start = at("2027-01-05 10:00", newYork)
        edit.startZone = newYork
        edit.recurrence = ["RRULE:FREQ=DAILY"]
        edit.reminders = Event.Reminders(useDefault: false, overrides: [Reminder(argument: "popup:15")!])
        edit.notify = .external
        let change = try Server().shown.creating(edit, in: "home", zone: newYork)
        let write = EventWrite(.create(edit, calendar: "home"), change: change)
        let read = try JSONDecoder().decode(EventWrite.self, from: JSONEncoder().encode(write))
        guard case .create(let kept, "home") = read.call else { Issue.record("wrong call"); return }
        #expect(kept.start == edit.start && kept.startZone == newYork && kept.recurrence == edit.recurrence && kept.notify == .external)
        #expect(kept.reminders?.overrides?.first?.minutes == 15)
        let made = try #require(read.change.added.first)
        #expect(made.calendar == "home" && made.summary == "Plan" && made.start.zone == newYork)
    }
}
