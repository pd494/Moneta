import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, #"{"id":"work","summary":"Work","accessRole":"owner"}"#)
private let news = try! decode(CalendarListEntry.self, #"{"id":"news","summary":"News","accessRole":"reader"}"#)

@MainActor private final class Phone {
    let database = LocalDatabase()
    var error: (any Error)?
    var sent = 0
    var failed = 0
    var changes: CalendarChanges!

    init() { restart() }

    func restart() {
        changes = CalendarChanges(database, retryDelay: .milliseconds(5)) { [unowned self] _ in
            sent += 1
            if let error { throw error }
        } done: { [unowned self] _, error in
            if error != nil { failed += 1 }
        }
    }

    var names: [String] {
        var loaded = LoadedCalendars()
        loaded.add(.calendars([work, news]))
        changes.apply(to: &loaded)
        return loaded.calendars.map(\.name)
    }

    func rename(_ name: String) { changes.add(CalendarChange(work, .edit(CalendarEdit(name: name)))) }
}

@MainActor struct CalendarChangesTests {
    @Test func offlineChangesSurviveARestartAndAreSentInOrder() async throws {
        let phone = Phone()
        phone.error = URLError(.notConnectedToInternet)
        phone.rename("Office")
        phone.changes.add(CalendarChange(news, .remove(.unsubscribe)))
        await phone.changes.finishSending()
        phone.restart()
        await phone.changes.finishSending()
        #expect(phone.names == ["Office"] && phone.changes.hasUnsent && phone.failed == 0)
        phone.error = nil
        for _ in 0..<200 where phone.changes.hasUnsent { try await Task.sleep(for: .milliseconds(10)) }
        phone.restart()
        #expect(!phone.changes.hasUnsent && phone.names == ["Office"])
        #expect(phone.changes.confirm(phone.changes.sent, by: .calendars([])))
        #expect(phone.names == ["Work", "News"])
    }

    @Test func aRefusedChangeIsUndoneAndTheNextOneIsSent() async {
        let phone = Phone()
        phone.error = HTTPError(403, "no")
        phone.rename("Office")
        #expect(phone.names == ["Office", "News"])
        await phone.changes.finishSending()
        #expect(phone.names == ["Work", "News"] && phone.failed == 1)
        phone.error = nil
        phone.rename("Studio")
        await phone.changes.finishSending()
        #expect(phone.names == ["Studio", "News"])
    }

    @Test func aBrokenServerIsTriedFiveTimes() async {
        let phone = Phone()
        phone.error = HTTPError(500, "down")
        phone.rename("Office")
        for _ in 0..<200 where phone.changes.hasUnsent { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(phone.sent == 5 && phone.failed == 1 && !phone.changes.hasUnsent)
    }

    @Test func aRemovalLeavesTheOtherAccountsCopyAndEndsWithItsAccount() async {
        let phone = Phone()
        phone.changes.add(CalendarChange(news.owned(by: "a"), .remove(.unsubscribe)))
        await phone.changes.finishSending()
        var loaded = LoadedCalendars()
        for account in ["a", "b"] { loaded.add(.calendars([news], account: account)) }
        phone.changes.apply(to: &loaded)
        #expect(loaded.calendars.map(\.account) == ["b"])
        #expect(!phone.changes.confirm(phone.changes.sent, by: .accounts(["a", "b"])))
        #expect(phone.changes.confirm(phone.changes.sent, by: .accounts(["b"])))
    }

    @Test func aRemovalThatWasNotSentCanBeWithdrawn() async {
        let phone = Phone()
        phone.error = URLError(.notConnectedToInternet)
        phone.changes.add(CalendarChange(news, .remove(.unsubscribe)))
        await phone.changes.finishSending()
        #expect(phone.names == ["Work"])
        #expect(phone.changes.withdrawRemoval(of: "news"))
        #expect(phone.names == ["Work", "News"] && !phone.changes.hasUnsent)
    }
}
