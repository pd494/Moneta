import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct RecurringTests {
    let google: Google
    let la = "America/Los_Angeles"
    let ny = "America/New_York"
    let kolkata = "Asia/Kolkata"

    init() async throws {
        google = try await Google()
    }

    func rules(_ id: String) async throws -> [String] {
        try await google.event(id)["recurrence"] as? [String] ?? []
    }

    func listed(_ series: String, deleted: Bool = false, zone: String? = nil) async throws -> [Object] {
        var query = "?maxResults=250&showDeleted=\(deleted)"
        if let zone { query += "&timeZone=\(google.moneta.segment(zone))" }
        return try await google.items(google.eventPath(series) + "/instances" + query).sorted { value($0, "id")! < value($1, "id")! }
    }

    func starts(_ series: String, zone: String? = nil) async throws -> [String] {
        try await listed(series, zone: zone).map { value($0, "start", "dateTime") ?? value($0, "start", "date") ?? "-" }
    }

    func dates(_ series: String) async throws -> [String] {
        try await starts(series, zone: la).map { String($0.prefix(10)) }
    }

    func titles(_ series: String) async throws -> [String] {
        try await listed(series).map { value($0, "summary") ?? "-" }
    }

    func ids(_ series: String) async throws -> [String] {
        try await listed(series).map { value($0, "id") ?? "-" }
    }

    func stable(_ objects: [Object]) -> [NSDictionary] {
        objects.map { object in
            var object = object
            for key in ["etag", "updated", "sequence"] { object[key] = nil }
            return NSDictionary(dictionary: object)
        }
    }

    func exists(_ id: String) async throws -> Bool {
        let reply = try await google.call("GET", google.eventPath(id))
        return reply.status == 200 && value(reply.object, "status") != "cancelled"
    }

    func scoped(_ body: () async throws -> Void) async throws {
        do {
            try await body()
        } catch {
            await sweep()
            throw error
        }
        await sweep()
    }

    func sweep() async {
        for year in [2031, 2039, 2043, 2044, 2045, 2046, 2052, 2054, 2056, 2057, 2058, 2059, 2061, 2063, 2064] {
            let window = "?timeMin=\(year)-01-01T00:00:00Z&timeMax=\(year + 1)-01-01T00:00:00Z&maxResults=2500"
            for event in (try? await google.items(google.eventPath() + window)) ?? [] {
                guard value(event, "summary")?.hasPrefix("Moneta e2e") == true, event["recurringEventId"] == nil else { continue }
                _ = try? await google.call("DELETE", google.eventPath(value(event, "id")!) + "?sendUpdates=none")
            }
        }
    }

    func series(
        _ title: String, start: String, rule: String, zone: String? = nil, allDay: Bool = false,
        _ configure: (inout EventEdit) -> Void = { _ in }
    ) async throws -> Event {
        let zone = zone ?? la
        var edit = EventEdit()
        edit.title = title
        edit.start = at(start, zone)
        edit.startZone = TimeZone(identifier: zone)
        edit.recurrence = [rule]
        edit.allDay = allDay ? true : nil
        configure(&edit)
        return try await google.moneta.createEvent(in: testCalendar, edit)
    }

    func change(_ id: String, _ scope: Scope, _ edit: EventEdit) async throws -> Event {
        try await google.moneta.editEvent(id, in: testCalendar, scope: scope, edit)
    }

    @Test func everyFriendlyRepeatFormIsStoredAsGoogleStoresIt() async throws {
        try await scoped {
            let start = at("2031-01-06 09:00", la)
            let forms: [(RepeatPreset, String)] = [
                (.daily, "RRULE:FREQ=DAILY;COUNT=3"),
                (.weekdays, "RRULE:FREQ=WEEKLY;COUNT=3;BYDAY=MO,TU,WE,TH,FR"),
                (.weekly, "RRULE:FREQ=WEEKLY;COUNT=3;BYDAY=MO"),
                (.monthly, "RRULE:FREQ=MONTHLY;COUNT=3;BYMONTHDAY=6"),
                (.monthlyWeekday, "RRULE:FREQ=MONTHLY;COUNT=3;BYDAY=1MO"),
                (.yearly, "RRULE:FREQ=YEARLY;COUNT=3"),
            ]
            for (form, expected) in forms {
                let rule = form.rule(starting: start, in: TimeZone(identifier: la)!)
                let event = try await series("Moneta e2e form", start: "2031-01-06 09:00", rule: rule) { $0.count = 3 }
                #expect(try await rules(event.id) == [expected])
                #expect(try await listed(event.id).count == 3)
            }
            let rule = RepeatPreset.weekly.rule(starting: start, in: TimeZone(identifier: la)!)
            let event = try await series("Moneta e2e custom", start: "2031-01-06 09:00", rule: rule) {
                $0.every = 2
                $0.days = ["MO", "WE"]
                $0.until = at("2031-03-01", la)
            }
            #expect(try await rules(event.id) == ["RRULE:FREQ=WEEKLY;UNTIL=20310301T075959Z;INTERVAL=2;BYDAY=MO,WE"])
            #expect(
                try await starts(event.id, zone: la).prefix(5)
                    == ["2031-01-06T09:00:00-08:00", "2031-01-08T09:00:00-08:00", "2031-01-20T09:00:00-08:00", "2031-01-22T09:00:00-08:00", "2031-02-03T09:00:00-08:00"])
            let allDay = try await series(
                "Moneta e2e all-day form", start: "2031-01-06", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20310120", allDay: true)
            #expect(try await starts(allDay.id) == ["2031-01-06", "2031-01-13", "2031-01-20"])
        }
    }

    @Test func draggingOneInstanceForwardThenBackLeavesItAsBefore() async throws {
        try await scoped {
            let event = try await series("Moneta e2e drag one", start: "2031-01-06 09:00", rule: "RRULE:FREQ=WEEKLY;COUNT=3")
            let instance = try await ids(event.id)[1]
            let before = try await stable(listed(event.id) + [google.event(event.id)])
            let moved = try await change(instance, .this, edit { $0.start = at("2031-01-15 14:15", la) })
            #expect(moved.id == instance)
            let forward = try await starts(event.id, zone: la)
            #expect(forward[1] == "2031-01-15T14:15:00-08:00")
            let restored = try await change(instance, .this, edit { $0.start = at("2031-01-13 09:00", la) })
            #expect(restored.id == instance)
            let after = try await stable(listed(event.id) + [google.event(event.id)])
            #expect(after == before)
        }
    }

    @Test func movingAllByADayRewritesByDayAndKeepsTheWallClock() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e all MWF", start: "2031-01-06 09:00", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=6")
            let wednesday = try await ids(event.id)[1]
            let moved = try await change(wednesday, .all, edit { $0.start = at("2031-01-09 10:30", la) })
            #expect(moved.id == event.id)
            #expect(try await rules(event.id) == ["RRULE:FREQ=WEEKLY;COUNT=6;BYDAY=TU,TH,SA"])
            #expect(
                try await starts(event.id, zone: la)
                    == ["2031-01-07T10:30:00-08:00", "2031-01-09T10:30:00-08:00", "2031-01-11T10:30:00-08:00",
                        "2031-01-14T10:30:00-08:00", "2031-01-16T10:30:00-08:00", "2031-01-18T10:30:00-08:00"])
            #expect(value(try await google.event(event.id), "end", "dateTime") == "2031-01-07T11:30:00-08:00")
        }
    }

    @Test func draggingAnEdgeOfAllChangesOnlyTheStartOrTheEnd() async throws {
        try await scoped {
            let event = try await series("Moneta e2e all edge", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=3")
            let second = try await ids(event.id)[1]
            _ = try await change(second, .all, edit { $0.end = at("2031-01-07 11:00", la) })
            let stored = try await google.event(event.id)
            #expect(value(stored, "start", "dateTime") == "2031-01-06T09:00:00-08:00")
            #expect(value(stored, "end", "dateTime") == "2031-01-06T11:00:00-08:00")
            _ = try await change(second, .all, edit { $0.start = at("2031-01-07 08:00", la); $0.keepEnd = true })
            let resized = try await google.event(event.id)
            #expect(value(resized, "start", "dateTime") == "2031-01-06T08:00:00-08:00")
            #expect(value(resized, "end", "dateTime") == "2031-01-06T11:00:00-08:00")
        }
    }

    @Test func followingFromTheThirdOfACountSeriesWithACancelledEarlierInstance() async throws {
        try await scoped {
            let event = try await series("Moneta e2e count 10", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=10")
            let all = try await ids(event.id)
            try await google.moneta.deleteEvent(all[1], in: testCalendar)
            let tailId = try await change(all[2], .following, edit { $0.title = "Moneta e2e count tail" }).id
            #expect(tailId != event.id)
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;UNTIL=20310108T165959Z"])
            #expect(try await rules(tailId) == ["RRULE:FREQ=DAILY;COUNT=8"])
            #expect(try await starts(event.id, zone: la) == ["2031-01-06T09:00:00-08:00"])
            #expect(try await listed(event.id, deleted: true).count == 2)
            let tailStarts = try await starts(tailId, zone: la)
            #expect(tailStarts.count == 8)
            #expect(tailStarts.first == "2031-01-08T09:00:00-08:00")
            #expect(tailStarts.last == "2031-01-15T09:00:00-08:00")
            #expect(try await titles(tailId) == Array(repeating: "Moneta e2e count tail", count: 8))
            #expect(try await titles(event.id) == ["Moneta e2e count 10"])
        }
    }

    @Test func followingOnAnAllDaySeriesEndsTheOldOneOnThePreviousDate() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e all-day split", start: "2031-01-06", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20310210", allDay: true)
            let third = try await ids(event.id)[2]
            let tailId = try await change(third, .following, edit { $0.title = "Moneta e2e all-day tail" }).id
            #expect(try await rules(event.id) == ["RRULE:FREQ=WEEKLY;UNTIL=20310119;BYDAY=MO"])
            #expect(try await rules(tailId) == ["RRULE:FREQ=WEEKLY;UNTIL=20310210;BYDAY=MO"])
            #expect(try await starts(event.id) == ["2031-01-06", "2031-01-13"])
            #expect(try await starts(tailId) == ["2031-01-20", "2031-01-27", "2031-02-03", "2031-02-10"])
            let stored = try await google.event(tailId)
            #expect(value(stored, "start", "date") == "2031-01-20")
            #expect(value(stored, "end", "date") == "2031-01-21")
        }
    }

    @Test func followingAtTheFirstInstanceEditsTheWholeSeries() async throws {
        try await scoped {
            let event = try await series("Moneta e2e first", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=3")
            let first = try await ids(event.id)[0]
            let result = try await change(first, .following, edit { $0.title = "Moneta e2e first renamed" })
            #expect(result.id == event.id)
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;COUNT=3"])
            #expect(try await titles(event.id) == Array(repeating: "Moneta e2e first renamed", count: 3))
            try await google.moneta.deleteEvent(first, in: testCalendar, scope: .following)
            #expect(try await exists(event.id) == false)
        }
    }

    @Test func followingFromTheFirstMovedInstanceEditsTheWholeSeriesAndKeepsDeletedDates() async throws {
        try await scoped {
            let event = try await series("Moneta e2e first moved", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            _ = try await change(all[0], .this, edit { $0.start = at("2031-05-05 11:00", la) })
            _ = try await change(all[2], .this, edit { $0.title = "Moneta e2e own" })
            try await google.moneta.deleteEvent(all[3], in: testCalendar)
            let result = try await change(all[0], .following, edit { $0.title = "Moneta e2e first new" })
            #expect(result.id == event.id)
            #expect(try await dates(event.id) == ["2031-05-05", "2031-05-06", "2031-05-07", "2031-05-09"])
            #expect(
                try await starts(event.id, zone: la).map { String($0.dropFirst(11)) }
                    == Array(repeating: "11:00:00-07:00", count: 4))
            #expect(
                try await listed(event.id, zone: la).map { value($0, "end", "dateTime")!.dropFirst(11) }
                    == Array(repeating: "12:00:00-07:00", count: 4))
            #expect(
                try await titles(event.id)
                    == Array(repeating: "Moneta e2e first new", count: 4))
        }
    }

    @Test func followingTwiceOnTheSameSeriesKeepsEveryDateOnce() async throws {
        try await scoped {
            let event = try await series("Moneta e2e twice", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=10")
            let first = try await ids(event.id)[3]
            let second = try await change(first, .following, edit { $0.title = "Moneta e2e twice B" }).id
            let third = try await change(try await ids(second)[3], .following, edit { $0.title = "Moneta e2e twice C" }).id
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;UNTIL=20310109T165959Z"])
            #expect(try await rules(second) == ["RRULE:FREQ=DAILY;UNTIL=20310112T165959Z"])
            #expect(try await rules(third) == ["RRULE:FREQ=DAILY;COUNT=4"])
            let dates = try await starts(event.id) + starts(second) + starts(third)
            #expect(dates.map { String($0.prefix(10)) } == (6...15).map { String(format: "2031-01-%02d", $0) })
            #expect(try await titles(third) == Array(repeating: "Moneta e2e twice C", count: 4))
        }
    }

    @Test func aSeriesKeepsItsWallClockAcrossDST() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e dst", start: "2031-03-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=6", zone: ny)
            #expect(
                try await starts(event.id, zone: ny)
                    == ["2031-03-06T09:00:00-05:00", "2031-03-07T09:00:00-05:00", "2031-03-08T09:00:00-05:00",
                        "2031-03-09T09:00:00-04:00", "2031-03-10T09:00:00-04:00", "2031-03-11T09:00:00-04:00"])
            let afterChange = try await ids(event.id)[4]
            _ = try await change(afterChange, .all, edit { $0.start = at("2031-03-10 10:00", ny) })
            #expect(
                try await starts(event.id, zone: ny)
                    == ["2031-03-06T10:00:00-05:00", "2031-03-07T10:00:00-05:00", "2031-03-08T10:00:00-05:00",
                        "2031-03-09T10:00:00-04:00", "2031-03-10T10:00:00-04:00", "2031-03-11T10:00:00-04:00"])
            #expect(value(try await google.event(event.id), "start", "timeZone") == ny)

            let split = try await ids(event.id)[3]
            let tailId = try await change(split, .following, EventEdit()).id
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;UNTIL=20310309T135959Z"])
            #expect(value(try await google.event(tailId), "start", "timeZone") == ny)
            #expect(try await starts(tailId, zone: ny).first == "2031-03-09T10:00:00-04:00")
        }
    }

    @Test func aTimedUntilSeriesEndsOneSecondBeforeTheSplitInUTC() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e until", start: "2031-03-06 09:00", rule: "RRULE:FREQ=DAILY;UNTIL=20310312T170000Z", zone: ny)
            let split = try await ids(event.id)[4]
            let tailId = try await change(split, .following, EventEdit()).id
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;UNTIL=20310310T125959Z"])
            #expect(try await rules(tailId) == ["RRULE:FREQ=DAILY;UNTIL=20310312T170000Z"])
            #expect(try await starts(event.id, zone: ny).last == "2031-03-09T09:00:00-04:00")
            #expect(try await starts(tailId, zone: ny).first == "2031-03-10T09:00:00-04:00")
        }
    }

    @Test func aKolkataSeriesMovedFromALosAngelesViewChangesTheWallClockInKolkata() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e kolkata", start: "2031-01-06 09:00", rule: "RRULE:FREQ=WEEKLY;COUNT=6;BYDAY=MO,WE", zone: kolkata)
            let wednesday = try await ids(event.id)[1]
            let shown = try await google.moneta.event(wednesday, in: testCalendar)
            #expect(shown.start.instant(in: TimeZone(identifier: la)!) == at("2031-01-07 19:30", la))

            _ = try await change(wednesday, .all, edit { $0.start = at("2031-01-07 20:30", la) })
            #expect(try await rules(event.id) == ["RRULE:FREQ=WEEKLY;COUNT=6;BYDAY=MO,WE"])
            #expect(try await starts(event.id, zone: kolkata).first == "2031-01-06T10:00:00+05:30")

            _ = try await change(try await ids(event.id)[1], .all, edit { $0.start = at("2031-01-08 20:30", la) })
            let stored = try await google.event(event.id)
            #expect(try await rules(event.id) == ["RRULE:FREQ=WEEKLY;COUNT=6;BYDAY=TU,TH"])
            #expect(value(stored, "start", "timeZone") == kolkata)
            #expect(try await starts(event.id, zone: kolkata).prefix(2) == ["2031-01-07T10:00:00+05:30", "2031-01-09T10:00:00+05:30"])
        }
    }

    @Test func monthlyOnThe31stSkipsShortMonthsAndSplitsByCount() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e 31st", start: "2031-01-31 09:00", rule: "RRULE:FREQ=MONTHLY;BYMONTHDAY=31;COUNT=5")
            #expect(
                try await dates(event.id)
                    == ["2031-01-31", "2031-03-31", "2031-05-31", "2031-07-31", "2031-08-31"])
            let may = try await ids(event.id)[2]
            let tailId = try await change(may, .following, EventEdit()).id
            #expect(try await rules(event.id) == ["RRULE:FREQ=MONTHLY;UNTIL=20310531T155959Z;BYMONTHDAY=31"])
            #expect(try await rules(tailId) == ["RRULE:FREQ=MONTHLY;COUNT=3;BYMONTHDAY=31"])
            #expect(
                try await dates(tailId) == ["2031-05-31", "2031-07-31", "2031-08-31"])

            _ = try await change(try await ids(tailId)[1], .all, edit { $0.start = at("2031-07-30 09:00", la) })
            #expect(try await rules(tailId) == ["RRULE:FREQ=MONTHLY;COUNT=3;BYMONTHDAY=30"])
            #expect(
                try await dates(tailId) == ["2031-05-30", "2031-06-30", "2031-07-30"])
        }
    }

    @Test func monthlyOnTheLastFridayMovedByADayBecomesTheLastThursday() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e last friday", start: "2031-01-31 09:00", rule: "RRULE:FREQ=MONTHLY;BYDAY=-1FR;COUNT=4")
            #expect(
                try await dates(event.id) == ["2031-01-31", "2031-02-28", "2031-03-28", "2031-04-25"])
            _ = try await change(try await ids(event.id)[1], .all, edit { $0.start = at("2031-02-27 09:00", la) })
            #expect(try await rules(event.id) == ["RRULE:FREQ=MONTHLY;COUNT=4;BYDAY=-1TH"])
            #expect(
                try await dates(event.id) == ["2031-01-30", "2031-02-27", "2031-03-27", "2031-04-24"])
        }
    }

    @Test func deletingOneInstanceCancelsOnlyThatInstance() async throws {
        try await scoped {
            let event = try await series("Moneta e2e delete one", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=3")
            let second = try await ids(event.id)[1]
            try await google.moneta.deleteEvent(second, in: testCalendar)
            #expect(try await dates(event.id) == ["2031-01-06", "2031-01-08"])
            let all = try await listed(event.id, deleted: true)
            #expect(all.map { value($0, "status") } == ["confirmed", "cancelled", "confirmed"])
            let window = try await google.moneta.events(in: [testCalendar], from: at("2031-01-01", la), to: at("2031-02-01", la))
            #expect(window.filter { $0.recurringEventId == event.id }.map(\.id) == (try await ids(event.id)))
        }
    }

    @Test func deletingFollowingEndsTheSeriesAndDeletingAllRemovesIt() async throws {
        try await scoped {
            let counted = try await series("Moneta e2e delete count", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            try await google.moneta.deleteEvent(try await ids(counted.id)[2], in: testCalendar, scope: .following)
            #expect(try await rules(counted.id) == ["RRULE:FREQ=DAILY;UNTIL=20310108T165959Z"])
            #expect(try await starts(counted.id, zone: la).count == 2)

            let until = try await series(
                "Moneta e2e delete until", start: "2031-02-03 09:00", rule: "RRULE:FREQ=DAILY;UNTIL=20310210T170000Z")
            try await google.moneta.deleteEvent(try await ids(until.id)[2], in: testCalendar, scope: .following)
            #expect(try await rules(until.id) == ["RRULE:FREQ=DAILY;UNTIL=20310205T165959Z"])
            #expect(try await dates(until.id) == ["2031-02-03", "2031-02-04"])

            try await google.moneta.deleteEvent(try await ids(until.id)[1], in: testCalendar, scope: .all)
            #expect(try await exists(until.id) == false)
        }
    }

    @Test func editingTheTitleOfAllKeepsTheOtherChangesOfAnEarlierException() async throws {
        try await scoped {
            let event = try await series("Moneta e2e keep", start: "2031-01-06 09:00", rule: "RRULE:FREQ=WEEKLY;COUNT=4")
            _ = try await change(try await ids(event.id)[1], .this, edit {
                $0.title = "Moneta e2e only this"
                $0.location = "Room 9"
                $0.start = at("2031-01-13 11:00", la)
            })
            _ = try await change(try await ids(event.id)[2], .all, edit { $0.title = "Moneta e2e whole" })
            let instances = try await listed(event.id)
            #expect(instances.map { value($0, "summary") } == Array(repeating: "Moneta e2e whole", count: 4))
            #expect(instances.map { value($0, "location") } == [nil, "Room 9", nil, nil])
            #expect(try await starts(event.id, zone: la)[1] == "2031-01-13T11:00:00-08:00")
            #expect(value(try await google.event(event.id), "summary") == "Moneta e2e whole")
        }
    }

    func tailWithExceptions(_ following: EventEdit) async throws -> (series: String, tail: String) {
        let event = try await series("Moneta e2e tail", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=10")
        let all = try await ids(event.id)
        _ = try await change(all[5], .this, edit { $0.start = at("2031-05-10 14:00", la) })
        _ = try await change(all[6], .this, edit { $0.title = "Moneta e2e own"; $0.location = "Room 9" })
        try await google.moneta.deleteEvent(all[7], in: testCalendar)
        return (event.id, try await change(all[3], .following, following).id)
    }

    @Test func followingKeepsUneditedExceptionFieldsAndDeletedDates() async throws {
        try await scoped {
            let (original, tail) = try await tailWithExceptions(edit { $0.title = "Moneta e2e new tail" })
            #expect(try await dates(tail) == ["2031-05-08", "2031-05-09", "2031-05-10", "2031-05-11", "2031-05-13", "2031-05-14"])
            #expect(
                try await starts(tail, zone: la).map { String($0.dropFirst(11)) }
                    == ["09:00:00-07:00", "09:00:00-07:00", "14:00:00-07:00", "09:00:00-07:00", "09:00:00-07:00", "09:00:00-07:00"])
            #expect(value(try await listed(tail, zone: la)[2], "end", "dateTime") == "2031-05-10T15:00:00-07:00")
            #expect(try await titles(tail) == Array(repeating: "Moneta e2e new tail", count: 6))
            #expect(try await listed(tail).map { value($0, "location") } == [nil, nil, nil, "Room 9", nil, nil])
            #expect(try await dates(original) == ["2031-05-05", "2031-05-06", "2031-05-07"])
        }
    }

    @Test func followingWithANewTimeDropsExceptionsAndKeepsDeletedDatesLikeGoogle() async throws {
        try await scoped {
            let (_, tail) = try await tailWithExceptions(edit { $0.start = at("2031-05-08 10:00", la) })
            #expect(try await dates(tail) == ["2031-05-08", "2031-05-09", "2031-05-10", "2031-05-11", "2031-05-13", "2031-05-14"])
            #expect(
                try await starts(tail, zone: la).map { String($0.dropFirst(11)) }
                    == Array(repeating: "10:00:00-07:00", count: 6))
            #expect(try await titles(tail) == Array(repeating: "Moneta e2e tail", count: 6))
        }
    }

    @Test func followingFromAMovedInstanceWithOnlyANewTitleStartsTheNewSeriesAtItsMovedTime() async throws {
        try await scoped {
            let event = try await series("Moneta e2e moved start", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=6")
            let moved = try await ids(event.id)[1]
            _ = try await change(moved, .this, edit { $0.start = at("2031-05-06 11:00", la) })
            let tail = try await change(moved, .following, edit { $0.title = "Moneta e2e moved tail" }).id
            #expect(try await rules(tail) == ["RRULE:FREQ=DAILY;COUNT=5"])
            #expect(value(try await google.event(tail), "start", "dateTime")?.contains("T11:00:00-07:00") == true)
            #expect(
                try await starts(tail, zone: la).map { String($0.dropFirst(8)) }
                    == ["06T11:00:00-07:00", "07T11:00:00-07:00", "08T11:00:00-07:00", "09T11:00:00-07:00", "10T11:00:00-07:00"])
            #expect(try await listed(tail, zone: la).map { value($0, "end", "dateTime")!.dropFirst(11) } == Array(repeating: "12:00:00-07:00", count: 5))
            #expect(try await titles(tail) == Array(repeating: "Moneta e2e moved tail", count: 5))
        }
    }

    @Test func followingFromAMovedInstanceWithOnlyANewEndRunsFromItsMovedStartToTheNewEnd() async throws {
        try await scoped {
            let event = try await series("Moneta e2e moved end", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=6")
            let moved = try await ids(event.id)[1]
            _ = try await change(moved, .this, edit { $0.start = at("2031-05-06 11:00", la) })
            let tail = try await change(moved, .following, edit { $0.end = at("2031-05-06 13:00", la) }).id
            let items = try await listed(tail, zone: la)
            #expect(items.map { value($0, "start", "dateTime")!.dropFirst(11) } == Array(repeating: "11:00:00-07:00", count: 5))
            #expect(items.map { value($0, "end", "dateTime")!.dropFirst(11) } == Array(repeating: "13:00:00-07:00", count: 5))
        }
    }

    @Test func followingFromAMovedInstanceWithOnlyANewStartKeepsItsMovedLength() async throws {
        try await scoped {
            let event = try await series("Moneta e2e moved length", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=6")
            let moved = try await ids(event.id)[1]
            _ = try await change(moved, .this, edit { $0.start = at("2031-05-06 11:00", la); $0.end = at("2031-05-06 12:30", la) })
            let tail = try await change(moved, .following, edit { $0.start = at("2031-05-06 14:00", la) }).id
            let items = try await listed(tail, zone: la)
            #expect(items.map { value($0, "start", "dateTime")!.dropFirst(11) } == Array(repeating: "14:00:00-07:00", count: 5))
            #expect(items.map { value($0, "end", "dateTime")!.dropFirst(11) } == Array(repeating: "15:30:00-07:00", count: 5))
        }
    }

    @Test func followingOverwritesEditedDescriptionAndKeepsLaterLocationException() async throws {
        try await scoped {
            let event = try await series("Moneta e2e notes", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=6")
            let all = try await ids(event.id)
            _ = try await change(all[1], .this, edit { $0.description = "Moneta e2e old" })
            _ = try await change(all[2], .this, edit { $0.description = "Moneta e2e note"; $0.location = "Moneta e2e room" })
            let tail = try await change(all[1], .following, edit { $0.description = "Moneta e2e new" }).id
            let items = try await listed(tail)
            #expect(items.map { value($0, "description") } == Array(repeating: "Moneta e2e new", count: 5))
            #expect(items.map { value($0, "location") } == [nil, "Moneta e2e room", nil, nil, nil])
        }
    }

    @Test func aWeekdaysSeriesMadeOnAWeekendKeepsItsWeekendStart() async throws {
        try await scoped {
            let weekdays = RepeatPreset.weekdays.rule(starting: at("2031-01-04 09:00", la), in: TimeZone(identifier: la)!)
            for (day, expected) in [
                ("2031-01-04", ["2031-01-04", "2031-01-06", "2031-01-07", "2031-01-08"]),
                ("2031-01-05", ["2031-01-05", "2031-01-06", "2031-01-07", "2031-01-08"]),
            ] {
                let event = try await series("Moneta e2e weekend weekdays", start: day + " 09:00", rule: weekdays) { $0.count = 3 }
                #expect(value(try await google.event(event.id), "start", "dateTime")?.hasPrefix(day) == true)
                #expect(try await dates(event.id) == expected)
            }
        }
    }

    @Test func editingTheRepeatChangesTheRuleStopsTheSeriesAndMakesASingleEventRepeat() async throws {
        try await scoped {
            let zone = TimeZone(identifier: la)!
            let event = try await series(
                "Moneta e2e repeat", start: "2031-01-06 09:00", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=6")
            let wednesday = try await ids(event.id)[1]
            let rule = RepeatPreset.weekly.rule(starting: at("2031-01-08 09:00", la), in: zone)
            _ = try await change(wednesday, .all, edit { $0.recurrence = [rule]; $0.days = ["TU", "TH"]; $0.count = 4 })
            #expect(try await rules(event.id) == ["RRULE:FREQ=WEEKLY;COUNT=4;BYDAY=TU,TH"])
            #expect(try await dates(event.id) == ["2031-01-07", "2031-01-09", "2031-01-14", "2031-01-16"])

            _ = try await change(try await ids(event.id)[0], .all, edit { $0.recurrence = [] })
            #expect(try await rules(event.id) == [])
            #expect(value(try await google.event(event.id), "start", "dateTime") == "2031-01-07T09:00:00-08:00")

            let plain = try await google.moneta.createEvent(
                in: testCalendar, edit { $0.title = "Moneta e2e plain"; $0.start = at("2031-02-05 09:00", la); $0.startZone = zone })
            let daily = RepeatPreset.daily.rule(starting: at("2031-02-05 09:00", la), in: zone)
            _ = try await change(plain.id, .this, edit { $0.recurrence = [daily]; $0.count = 3 })
            #expect(try await rules(plain.id) == ["RRULE:FREQ=DAILY;COUNT=3"])
            #expect(try await dates(plain.id) == ["2031-02-05", "2031-02-06", "2031-02-07"])
        }
    }

    @Test func stoppingTheRepeatFromAnInstanceOnEndsTheOldSeriesAndLeavesOneEvent() async throws {
        try await scoped {
            let event = try await series("Moneta e2e stop", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let third = try await ids(event.id)[2]
            let single = try await change(third, .following, edit { $0.recurrence = [] })
            #expect(single.id != event.id)
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;UNTIL=20310108T165959Z"])
            #expect(try await rules(single.id) == [])
            #expect(value(try await google.event(single.id), "start", "dateTime") == "2031-01-08T09:00:00-08:00")
        }
    }

    @Test func changingTheRepeatAndTheStartTogetherKeepsTheGivenRule() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e both", start: "2031-01-06 09:00", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=6")
            let wednesday = try await ids(event.id)[1]
            let rule = RepeatPreset.weekly.rule(starting: at("2031-01-09 10:00", la), in: TimeZone(identifier: la)!)
            _ = try await change(wednesday, .all, edit {
                $0.start = at("2031-01-09 10:00", la)
                $0.recurrence = [rule]
                $0.days = ["TU", "TH"]
                $0.count = 4
            })
            #expect(try await rules(event.id) == ["RRULE:FREQ=WEEKLY;COUNT=4;BYDAY=TU,TH"])
            #expect(
                try await starts(event.id, zone: la)
                    == ["2031-01-07T10:00:00-08:00", "2031-01-09T10:00:00-08:00", "2031-01-14T10:00:00-08:00", "2031-01-16T10:00:00-08:00"])
        }
    }

    @Test func changingTheZoneOfAllKeepsTheSameInstantsOnTheSameWeeklyPattern() async throws {
        try await scoped {
            let mondays = ["2031-01-06T20:30:00-08:00", "2031-01-13T20:30:00-08:00", "2031-01-20T20:30:00-08:00", "2031-01-27T20:30:00-08:00"]
            let zone = TimeZone(identifier: kolkata)
            let moved = try await series("Moneta e2e zone move", start: "2031-01-06 20:30", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4")
            _ = try await change(try await ids(moved.id)[1], .all, edit {
                $0.start = at("2031-01-14 10:00", kolkata)
                $0.startZone = zone
                $0.endZone = zone
            })
            #expect(try await rules(moved.id) == ["RRULE:FREQ=WEEKLY;COUNT=4;BYDAY=TU"])
            #expect(value(try await google.event(moved.id), "start", "timeZone") == kolkata)
            #expect(try await starts(moved.id, zone: la) == mondays)

            let zoneOnly = try await series("Moneta e2e zone only", start: "2031-01-06 20:30", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4")
            _ = try await change(try await ids(zoneOnly.id)[1], .all, edit { $0.startZone = zone; $0.endZone = zone })
            #expect(try await rules(zoneOnly.id) == ["RRULE:FREQ=WEEKLY;COUNT=4;BYDAY=TU"])
            #expect(try await starts(zoneOnly.id, zone: la) == mondays)
        }
    }

    @Test func followingOnTheDayTheClockSkipsKeepsTheWallClockOnLaterDays() async throws {
        try await scoped {
            let event = try await series("Moneta e2e gap", start: "2031-03-07 02:30", rule: "RRULE:FREQ=DAILY;COUNT=6")
            let gapDay = try await ids(event.id)[2]
            let tail = try await change(gapDay, .following, EventEdit()).id
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;UNTIL=20310309T102959Z"])
            #expect(
                try await starts(tail, zone: la)
                    == ["2031-03-09T03:30:00-07:00", "2031-03-10T02:30:00-07:00", "2031-03-11T02:30:00-07:00", "2031-03-12T02:30:00-07:00"])
        }
    }

    @Test func makingAnAllDaySeriesTimedAndBackKeepsItsLastDay() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e all-day to timed", start: "2031-09-01", rule: "RRULE:FREQ=WEEKLY;UNTIL=20310922;BYDAY=MO", allDay: true)
            _ = try await change(try await ids(event.id)[0], .all, edit {
                $0.allDay = false
                $0.start = at("2031-09-01 09:00", la)
                $0.startZone = TimeZone(identifier: la)
            })
            #expect(
                try await starts(event.id, zone: la)
                    == ["2031-09-01T09:00:00-07:00", "2031-09-08T09:00:00-07:00", "2031-09-15T09:00:00-07:00", "2031-09-22T09:00:00-07:00"])
            _ = try await change(try await ids(event.id)[1], .all, edit { $0.allDay = true })
            #expect(try await starts(event.id) == ["2031-09-01", "2031-09-08", "2031-09-15", "2031-09-22"])
        }
    }

    @Test func aFailedFollowingEditLeavesTheSeriesAsItWas() async throws {
        try await scoped {
            let event = try await series("Moneta e2e failed split", start: "2031-10-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            await rejects(404) { try await change(try await ids(event.id)[2], .following, edit { $0.calendar = "moneta-e2e-missing" }) }
            let window = "?timeMin=2031-10-01T00:00:00Z&timeMax=2031-11-01T00:00:00Z"
            let masters = try await google.items("calendars/\(google.moneta.segment(testCalendar))/events" + window)
            #expect(masters.filter { value($0, "summary") == "Moneta e2e failed split" }.count == 1)
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;COUNT=5"])
        }
    }

    @Test func aDeletedInstanceStaysDeletedAfterFollowing() async throws {
        try await scoped {
            let event = try await series("Moneta e2e keep deleted", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=6")
            let all = try await ids(event.id)
            try await google.moneta.deleteEvent(all[4], in: testCalendar)
            let tail = try await change(all[2], .following, EventEdit()).id
            #expect(try await dates(tail) == ["2031-01-08", "2031-01-09", "2031-01-11"])
            #expect(try await dates(event.id) == ["2031-01-06", "2031-01-07"])
        }
    }

    @Test func aDeletedInstanceStaysDeletedWhenAllMoveToAnotherTimeOrDay() async throws {
        try await scoped {
            let event = try await series("Moneta e2e deleted then all", start: "2031-11-03 09:00", rule: "RRULE:FREQ=WEEKLY;COUNT=4")
            let all = try await ids(event.id)
            try await google.moneta.deleteEvent(all[2], in: testCalendar)
            _ = try await change(all[1], .all, edit { $0.start = at("2031-11-10 11:00", la) })
            #expect(try await starts(event.id, zone: la) == ["2031-11-03T11:00:00-08:00", "2031-11-10T11:00:00-08:00", "2031-11-24T11:00:00-08:00"])
            _ = try await change(try await ids(event.id)[1], .all, edit { $0.start = at("2031-11-11 11:00", la) })
            #expect(try await dates(event.id) == ["2031-11-04", "2031-11-11", "2031-11-25"])
        }
    }

    @Test func anEventMovedOntoADeletedDateShows() async throws {
        try await scoped {
            let event = try await series("Moneta e2e onto deleted", start: "2031-03-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            try await google.moneta.deleteEvent(all[2], in: testCalendar)
            _ = try await change(all[1], .all, edit { $0.start = at("2031-03-04 09:00", la) })
            let shown = try await dates(event.id)
            #expect(shown == ["2031-03-03", "2031-03-04", "2031-03-06", "2031-03-07"])
        }
    }

    @Test func followingTwiceAcrossADeletedSlotKeepsGoogleCalendarsDates() async throws {
        try await scoped {
            let event = try await series("Moneta e2e exdate count", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=6")
            try await google.moneta.deleteEvent(try await ids(event.id)[3], in: testCalendar)
            let first = try await change(try await ids(event.id)[2], .following, EventEdit()).id
            #expect(try await dates(first) == ["2031-05-07", "2031-05-09", "2031-05-10"])
            let second = try await change(try await ids(first)[2], .following, EventEdit()).id
            #expect(try await dates(event.id) == ["2031-05-05", "2031-05-06"])
            #expect(try await dates(first) == ["2031-05-07", "2031-05-09"])
            #expect(try await dates(second) == ["2031-05-10"])
        }
    }

    @Test func movingTheTimeOfAllAfterAGapSplitMovesTheExcludedSlotToo() async throws {
        try await scoped {
            let event = try await series("Moneta e2e gap move", start: "2031-03-07 02:30", rule: "RRULE:FREQ=DAILY;COUNT=6")
            let tail = try await change(try await ids(event.id)[2], .following, EventEdit()).id
            _ = try await change(try await ids(tail)[1], .all, edit { $0.start = at("2031-03-10 09:00", la) })
            #expect(
                try await starts(tail, zone: la)
                    == ["2031-03-09T09:00:00-07:00", "2031-03-10T09:00:00-07:00", "2031-03-11T09:00:00-07:00", "2031-03-12T09:00:00-07:00"])
        }
    }

    @Test func aRepeatChangeOnOneInstanceIsRefusedAndLeavesTheSeriesAlone() async throws {
        try await scoped {
            let event = try await series("Moneta e2e repeat this", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=3")
            let before = try await stable(listed(event.id) + [google.event(event.id)])
            let weekly = RepeatPreset.weekly.rule(starting: at("2031-01-07 09:00", la), in: TimeZone(identifier: la)!)
            await rejects(400) { try await change(try await ids(event.id)[1], .this, edit { $0.recurrence = [weekly]; $0.count = 2 }) }
            #expect(try await stable(listed(event.id) + [google.event(event.id)]) == before)
        }
    }

    @Test func aRepeatChangeOfAllMovesStartToFirstMatch() async throws {
        try await scoped {
            let zone = TimeZone(identifier: la)!
            let event = try await series("Moneta e2e start match", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=60")
            let third = try await ids(event.id)[9]
            let rule = RepeatPreset.monthlyWeekday.rule(starting: at("2031-01-15 09:00", la), in: zone)
            _ = try await change(third, .all, edit { $0.recurrence = [rule]; $0.count = 3 })
            #expect(try await rules(event.id) == ["RRULE:FREQ=MONTHLY;COUNT=3;BYDAY=3WE"])
            #expect(try await dates(event.id) == ["2031-01-15", "2031-02-19", "2031-03-19"])

            let monthly = try await series("Moneta e2e start match day", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=60")
            let day = RepeatPreset.monthly.rule(starting: at("2031-01-31 09:00", la), in: zone)
            _ = try await change(try await ids(monthly.id)[25], .all, edit { $0.recurrence = [day]; $0.count = 3 })
            #expect(try await dates(monthly.id) == ["2031-01-31", "2031-03-31", "2031-05-31"])
        }
    }

    @Test func endingEveryAndOnApplyToTheExistingRule() async throws {
        try await scoped {
            let event = try await series("Moneta e2e restrict", start: "2031-01-06 09:00", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=6")
            let second = try await ids(event.id)[1]
            func restrict(every: Int? = nil, days: [String]? = nil, until: Date? = nil, count: Int? = nil) async throws {
                _ = try await change(second, .all, edit { $0.every = every; $0.days = days; $0.until = until; $0.count = count })
            }
            try await restrict(count: 3)
            #expect(try await rules(event.id) == ["RRULE:FREQ=WEEKLY;COUNT=3;BYDAY=MO"])
            #expect(try await dates(event.id) == ["2031-01-06", "2031-01-13", "2031-01-20"])
            try await restrict(until: at("2031-02-11", la))
            #expect(try await dates(event.id) == ["2031-01-06", "2031-01-13", "2031-01-20", "2031-01-27", "2031-02-03", "2031-02-10"])
            try await restrict(every: 2, days: ["TU", "TH"])
            #expect(try await dates(event.id) == ["2031-01-07", "2031-01-09", "2031-01-21", "2031-01-23", "2031-02-04", "2031-02-06"])
        }
    }

    @Test func deletingAnInstanceTheSeriesNoLongerHasAnswers410WithAnyScope() async throws {
        try await scoped {
            let event = try await series("Moneta e2e past end", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;UNTIL=20310110T170000Z")
            let removed = try await ids(event.id)[3]
            _ = try await change(removed, .following, EventEdit())
            for scope in [Scope.this, .following, .all] {
                await rejects(410, "deleted") { try await google.moneta.deleteEvent(removed, in: testCalendar, scope: scope) }
            }
        }
    }

    @Test func followingWithRuleOptionsKeepsTheDeletedDates() async throws {
        try await scoped {
            func tail(_ rule: String, deleting: Int, _ configure: (inout EventEdit) -> Void) async throws -> String {
                let event = try await series("Moneta e2e options", start: "2031-01-06 09:00", rule: rule)
                let all = try await ids(event.id)
                try await google.moneta.deleteEvent(all[deleting], in: testCalendar)
                return try await change(all[2], .following, edit(configure)).id
            }
            let daily = "RRULE:FREQ=DAILY;COUNT=12"
            let counted = try await tail(daily, deleting: 6) { $0.count = 8 }
            #expect(try await dates(counted) == ["2031-01-08", "2031-01-09", "2031-01-10", "2031-01-11", "2031-01-13", "2031-01-14", "2031-01-15"])
            let ended = try await tail(daily, deleting: 6) { $0.until = at("2031-01-15", la) }
            #expect(try await dates(ended) == ["2031-01-08", "2031-01-09", "2031-01-10", "2031-01-11", "2031-01-13", "2031-01-14"])
            let spaced = try await tail(daily, deleting: 6) { $0.every = 2 }
            #expect(try await dates(spaced).prefix(4) == ["2031-01-08", "2031-01-10", "2031-01-14", "2031-01-16"])
            let replaced = try await tail(daily, deleting: 6) { $0.recurrence = ["RRULE:FREQ=DAILY;COUNT=7"] }
            #expect(try await dates(replaced) == ["2031-01-08", "2031-01-09", "2031-01-10", "2031-01-11", "2031-01-13", "2031-01-14"])
            let weekly = try await tail("RRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=10", deleting: 4) { $0.days = ["MO", "TH"] }
            #expect(try await dates(weekly) == ["2031-01-13", "2031-01-16", "2031-01-23", "2031-01-27", "2031-01-30", "2031-02-03", "2031-02-06"])
        }
    }

    @Test func followingOnTheGapDayWithACountCoversThreeDays() async throws {
        try await scoped {
            let event = try await series("Moneta e2e gap count", start: "2031-03-07 02:30", rule: "RRULE:FREQ=DAILY;COUNT=6")
            let tail = try await change(try await ids(event.id)[2], .following, edit { $0.count = 3 }).id
            #expect(try await dates(tail) == ["2031-03-09", "2031-03-10", "2031-03-11"])
        }
    }

    @Test func movingAllFromNewYorkToLondonKeepsADeletedDateAfterTheClockChange() async throws {
        try await scoped {
            let london = TimeZone(identifier: "Europe/London")
            let event = try await series("Moneta e2e london", start: "2031-03-03 09:00", rule: "RRULE:FREQ=DAILY;COUNT=10", zone: ny)
            let all = try await ids(event.id)
            try await google.moneta.deleteEvent(all[7], in: testCalendar)
            let tail = try await change(all[1], .following, EventEdit()).id
            #expect(try await dates(tail).contains("2031-03-10") == false)
            _ = try await change(try await ids(tail)[0], .all, edit {
                $0.start = at("2031-03-04 09:00", "Europe/London")
                $0.startZone = london
                $0.endZone = london
            })
            let shown = try await starts(tail, zone: "Europe/London")
            #expect(shown.count == 8)
            #expect(shown.contains { $0.hasPrefix("2031-03-10") } == false)
            #expect(Set(shown.map { String($0.dropFirst(10)) }) == ["T09:00:00Z"])
        }
    }

    @Test func makingAnAllDaySeriesTimedAndBackKeepsItsDeletedDate() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e all-day exdate", start: "2031-01-06", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=6", allDay: true)
            let all = try await ids(event.id)
            try await google.moneta.deleteEvent(all[4], in: testCalendar)
            let tail = try await change(all[2], .following, EventEdit()).id
            #expect(try await starts(tail) == ["2031-01-20", "2031-01-27", "2031-02-10"])
            _ = try await change(try await ids(tail)[0], .all, edit {
                $0.allDay = false
                $0.start = at("2031-01-20 09:00", la)
                $0.startZone = TimeZone(identifier: la)
            })
            #expect(try await dates(tail) == ["2031-01-20", "2031-01-27", "2031-02-10"])
            #expect(try await starts(tail, zone: la).map { String($0.dropFirst(10)) } == Array(repeating: "T09:00:00-08:00", count: 3))
            _ = try await change(try await ids(tail)[1], .all, edit { $0.allDay = true })
            #expect(try await starts(tail) == ["2031-01-20", "2031-01-27", "2031-02-10"])
        }
    }

    @Test func aYearlyRepeatOfAllKeepsTheSeriesStart() async throws {
        try await scoped {
            let event = try await series("Moneta e2e yearly", start: "2031-01-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=10")
            _ = try await change(try await ids(event.id)[4], .all, edit { $0.recurrence = ["RRULE:FREQ=YEARLY;COUNT=3"] })
            #expect(try await dates(event.id) == ["2031-01-01", "2032-01-01", "2033-01-01"])
        }
    }

    @Test func rawRulesWithMonthsAndNegativeDaysKeepTheStartAndAddTheirDates() async throws {
        try await scoped {
            func moved(_ rule: String) async throws -> [String] {
                let event = try await series("Moneta e2e raw", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=400")
                _ = try await change(try await ids(event.id)[0], .all, edit { $0.recurrence = [rule] })
                return try await dates(event.id)
            }
            let yearly = try await moved("RRULE:FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=15;COUNT=2")
            let lastDay = try await moved("RRULE:FREQ=MONTHLY;BYMONTHDAY=-1;COUNT=3")
            let secondToLast = try await moved("RRULE:FREQ=MONTHLY;BYDAY=-2FR;COUNT=3")
            #expect(yearly == ["2031-03-15", "2032-03-15"])
            #expect(lastDay == ["2031-01-31", "2031-02-28", "2031-03-31"])
            #expect(secondToLast == ["2031-01-24", "2031-02-21", "2031-03-21"])
        }
    }

    @Test func aRawRuleTheStartCannotFollowIsRefusedWithoutChangingTheSeries() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e setpos", start: "2031-01-31 09:00", rule: "RRULE:FREQ=MONTHLY;BYSETPOS=-1;BYDAY=MO,TU,WE,TH,FR;COUNT=3")
            let before = try await stable(listed(event.id) + [google.event(event.id)])
            await rejects(400) { try await change(try await ids(event.id)[0], .all, edit { $0.start = at("2031-02-01 09:00", la) }) }
            #expect(try await stable(listed(event.id) + [google.event(event.id)]) == before)
        }
    }

    @Test func followingFromTheFirstInstanceToAnotherDayMatchesGoogleOnMatchingSlots() async throws {
        try await scoped {
            let event = try await series("Moneta e2e shift day", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            _ = try await change(all[2], .this, edit { $0.title = "Moneta e2e own" })
            _ = try await change(all[3], .this, edit { $0.start = at("2031-05-08 14:00", la) })
            _ = try await change(all[0], .following, edit { $0.start = at("2031-05-06 09:00", la) })
            #expect(try await dates(event.id) == ["2031-05-06", "2031-05-07", "2031-05-08", "2031-05-09", "2031-05-10"])
            #expect(
                try await starts(event.id, zone: la).map { String($0.dropFirst(11)) }
                    == Array(repeating: "09:00:00-07:00", count: 5))
            #expect(
                try await titles(event.id)
                    == ["Moneta e2e shift day", "Moneta e2e own", "Moneta e2e shift day", "Moneta e2e shift day", "Moneta e2e shift day"])
        }
    }

    @Test func followingFromTheFirstInstanceWithANewTimeKeepsTheMeetLink() async throws {
        try await scoped {
            let event = try await series("Moneta e2e meet first", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=3") { $0.meet = true }
            let link = try await google.event(event.id)["hangoutLink"] as? String
            #expect(link?.hasPrefix("https://meet.google.com/") == true)
            _ = try await change(try await ids(event.id)[0], .following, edit { $0.start = at("2031-05-05 10:00", la) })
            #expect(try await google.event(event.id)["hangoutLink"] as? String == link)
        }
    }

    @Test func followingFromAMovedInstanceWithKeepEndRunsFromTheNewStartToItsMovedEnd() async throws {
        try await scoped {
            let event = try await series("Moneta e2e keep end", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            _ = try await change(all[2], .this, edit { $0.start = at("2031-05-07 11:00", la); $0.end = at("2031-05-07 12:00", la) })
            let tail = try await change(all[2], .following, edit { $0.start = at("2031-05-07 11:30", la); $0.keepEnd = true }).id
            let items = try await listed(tail, zone: la)
            #expect(items.map { value($0, "start", "dateTime")!.dropFirst(11) } == Array(repeating: "11:30:00-07:00", count: 3))
            #expect(items.map { value($0, "end", "dateTime")!.dropFirst(11) } == Array(repeating: "12:00:00-07:00", count: 3))
        }
    }

    @Test func followingKeepsALaterClearedDescriptionAndLocation() async throws {
        try await scoped {
            let event = try await series("Moneta e2e cleared", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5") {
                $0.description = "Moneta e2e note"
                $0.location = "Moneta e2e room"
            }
            let all = try await ids(event.id)
            _ = try await change(all[2], .this, edit { $0.description = ""; $0.location = "" })
            let tail = try await change(all[1], .following, edit { $0.title = "Moneta e2e cleared tail" }).id
            let items = try await listed(tail)
            #expect(items.map { value($0, "description") } == ["Moneta e2e note", nil, "Moneta e2e note", "Moneta e2e note"])
            #expect(items.map { value($0, "location") } == ["Moneta e2e room", nil, "Moneta e2e room", "Moneta e2e room"])
        }
    }

    @Test func followingToAnotherZoneKeepsAnExceptionOnItsOwnInstant() async throws {
        try await scoped {
            let event = try await series("Moneta e2e zone keep", start: "2031-05-05 18:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            _ = try await change(all[3], .this, edit { $0.title = "Moneta e2e own" })
            let zone = TimeZone(identifier: kolkata)
            let tail = try await change(all[1], .following, edit { $0.startZone = zone; $0.endZone = zone }).id
            #expect(try await dates(tail) == ["2031-05-06", "2031-05-07", "2031-05-08", "2031-05-09"])
            #expect(try await titles(tail) == ["Moneta e2e zone keep", "Moneta e2e zone keep", "Moneta e2e own", "Moneta e2e zone keep"])
        }
    }

    func movingToAnotherCalendar(_ scope: Scope, from index: Int, _ configure: (inout EventEdit) -> Void = { _ in }, _ check: (String, [Object]) async throws -> Void) async throws {
        let other = try await google.moneta.createCalendar(name: "Moneta e2e \(UUID().uuidString)", description: nil, timeZone: nil).id
        do {
            try await scoped {
                let event = try await series("Moneta e2e move after", start: "2031-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=6")
                let all = try await ids(event.id)
                _ = try await change(all[3], .this, edit { $0.title = "Moneta e2e own" })
                _ = try await change(all[4], .this, edit { $0.start = at("2031-05-09 11:00", la) })
                let moved = try await change(all[index], scope, edit { configure(&$0); $0.calendar = other })
                #expect(moved.calendar == other)
                let path = google.eventPath(moved.id, in: other) + "/instances?maxResults=250&timeZone=\(google.moneta.segment(la))"
                let items = try await google.items(path).sorted { value($0, "id")! < value($1, "id")! }
                try await check(event.id, items)
            }
        } catch {
            try? await google.moneta.deleteCalendar(other)
            throw error
        }
        try await google.moneta.deleteCalendar(other)
    }

    @Test func followingWithMoveToKeepsLaterExceptionsInTheNewCalendar() async throws {
        try await movingToAnotherCalendar(.following, from: 1) { _, items in
            #expect(items.map { value($0, "summary") } == [
                "Moneta e2e move after", "Moneta e2e move after", "Moneta e2e own", "Moneta e2e move after", "Moneta e2e move after",
            ])
        }
    }

    @Test func followingWithMoveToAndANewTimeEndsTheOldSeriesAndDropsExceptionsLikeGoogle() async throws {
        try await movingToAnotherCalendar(.following, from: 1, { $0.start = at("2031-05-06 14:00", la) }) { source, items in
            let remaining = try await dates(source)
            #expect(remaining == ["2031-05-05"])
            #expect(items.map { value($0, "start", "dateTime")! } == [
                "2031-05-06T14:00:00-07:00", "2031-05-07T14:00:00-07:00", "2031-05-08T14:00:00-07:00", "2031-05-09T14:00:00-07:00", "2031-05-10T14:00:00-07:00",
            ])
            #expect(!items.map { value($0, "summary") }.contains("Moneta e2e own"))
        }
    }

    @Test func allWithMoveToAndANewTimeMovesTheSeriesAndDropsExceptionsLikeGoogle() async throws {
        try await movingToAnotherCalendar(.all, from: 1, { $0.start = at("2031-05-06 14:00", la) }) { source, items in
            let gone = try await google.call("GET", google.eventPath(source))
            #expect(gone.status == 404 || value(gone.object, "status") == "cancelled")
            #expect(items.map { String(value($0, "start", "dateTime")!.prefix(16)) } == [
                "2031-05-05T14:00", "2031-05-06T14:00", "2031-05-07T14:00", "2031-05-08T14:00", "2031-05-09T14:00", "2031-05-10T14:00",
            ])
            #expect(!items.map { value($0, "summary") }.contains("Moneta e2e own"))
        }
    }

    @Test func stoppingTheRepeatFollowingWithALaterExceptionLeavesOneEvent() async throws {
        try await scoped {
            let event = try await series("Moneta e2e stop later", start: "2039-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            _ = try await change(all[3], .this, edit { $0.title = "Moneta e2e own" })
            let single = try await change(all[1], .following, edit { $0.recurrence = [] })
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;UNTIL=20390506T155959Z"])
            #expect(try await rules(single.id) == [])
            #expect(value(try await google.event(single.id), "start", "dateTime") == "2039-05-06T09:00:00-07:00")
        }
    }

    @Test func followingFromAnAllDayInstanceOnALongDayKeepsOneDayEvents() async throws {
        try await scoped {
            let event = try await series("Moneta e2e all-day long day", start: "2039-11-03", rule: "RRULE:FREQ=DAILY;COUNT=6", allDay: true)
            let all = try await ids(event.id)
            let tail = try await change(all[3], .following, edit { $0.start = at("2039-11-07", la) }).id
            let items = try await listed(tail)
            #expect(items.map { value($0, "start", "date")! } == ["2039-11-07", "2039-11-08", "2039-11-09"])
            #expect(items.map { value($0, "end", "date")! } == ["2039-11-08", "2039-11-09", "2039-11-10"])
        }
    }

    @Test func followingWithALongerAllDayLengthReachesAnUntouchedDayTheClockChanges() async throws {
        try await scoped {
            let event = try await series("Moneta e2e all-day long", start: "2039-11-03", rule: "RRULE:FREQ=DAILY;COUNT=6", allDay: true)
            let all = try await ids(event.id)
            let tail = try await change(all[1], .following, edit { $0.end = at("2039-11-06", la) }).id
            let items = try await listed(tail)
            #expect(items.map { value($0, "start", "date")! } == ["2039-11-04", "2039-11-05", "2039-11-06", "2039-11-07", "2039-11-08"])
            #expect(items.map { value($0, "end", "date")! } == ["2039-11-06", "2039-11-07", "2039-11-08", "2039-11-09", "2039-11-10"])
        }
    }

    @Test func followingKeepsALaterAllDayInstanceOfATimedSeries() async throws {
        try await scoped {
            let event = try await series("Moneta e2e timed to day", start: "2039-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            _ = try await change(all[3], .this, edit { $0.allDay = true })
            let tail = try await change(all[1], .following, edit { $0.title = "Moneta e2e timed to day tail" }).id
            let items = try await listed(tail)
            #expect(items.map { value($0, "start", "date") } == [nil, nil, "2039-05-08", nil])
            #expect(items.map { value($0, "start", "dateTime") == nil } == [false, false, true, false])
            #expect(items.map { value($0, "summary") } == Array(repeating: "Moneta e2e timed to day tail", count: 4))
        }
    }

    @Test func followingWithoutMeetAndANewTimeDropsTheMeetLink() async throws {
        try await scoped {
            let event = try await series("Moneta e2e no meet", start: "2039-05-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=4") { $0.meet = true }
            #expect(try await google.event(event.id)["hangoutLink"] != nil)
            let tail = try await change(try await ids(event.id)[1], .following, edit { $0.start = at("2039-05-06 10:00", la); $0.meet = false }).id
            #expect(try await google.event(tail)["hangoutLink"] == nil)
            #expect(try await google.event(tail)["conferenceData"] == nil)
        }
    }

    @Test func followingFromTheGapDayWithAStartUsesTheGivenStart() async throws {
        try await scoped {
            let event = try await series("Moneta e2e gap start", start: "2039-03-11 02:30", rule: "RRULE:FREQ=DAILY;COUNT=6")
            let gapDay = try await ids(event.id)[2]
            let tail = try await change(gapDay, .following, edit { $0.start = at("2039-03-13 05:30", la) }).id
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;UNTIL=20390313T102959Z"])
            #expect(
                try await starts(tail, zone: la)
                    == ["2039-03-13T05:30:00-07:00", "2039-03-14T05:30:00-07:00", "2039-03-15T05:30:00-07:00", "2039-03-16T05:30:00-07:00"])
        }
    }

    @Test func followingFromAnAllDayExceptionOfATimedSeriesMakesAnAllDayTail() async throws {
        try await scoped {
            let event = try await series("Moneta e2e day exception", start: "2043-05-04 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let second = try await ids(event.id)[1]
            _ = try await change(second, .this, edit { $0.allDay = true })
            let tail = try await change(second, .following, edit { $0.title = "Moneta e2e day exception tail" }).id
            let stored = try await google.event(tail)
            #expect(value(stored, "start", "date") == "2043-05-05")
            #expect(value(stored, "end", "date") == "2043-05-06")
            #expect(value(stored, "start", "dateTime") == nil)
        }
    }

    @Test func followingFromATimedExceptionOfAnAllDaySeriesMakesATimedTail() async throws {
        try await scoped {
            let event = try await series("Moneta e2e timed exception", start: "2043-05-04", rule: "RRULE:FREQ=DAILY;COUNT=5", allDay: true)
            let second = try await ids(event.id)[1]
            _ = try await change(second, .this, edit { $0.allDay = false; $0.start = at("2043-05-05 14:00", la) })
            let tail = try await change(second, .following, edit { $0.title = "Moneta e2e timed exception tail" }).id
            let stored = try await google.event(tail)
            #expect(value(stored, "start", "dateTime") == "2043-05-05T14:00:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2043-05-05T15:00:00-07:00")
            #expect(value(stored, "start", "date") == nil)
        }
    }

    @Test func followingToAnotherZoneWithAStartAcrossTheDateLineKeepsALaterExceptionOnItsOwnInstant() async throws {
        try await scoped {
            let event = try await series("Moneta e2e line", start: "2043-05-04 22:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            _ = try await change(all[3], .this, edit { $0.title = "Moneta e2e own" })
            let zone = TimeZone(identifier: kolkata)
            let tail = try await change(all[2], .following, edit {
                $0.start = at("2043-05-06 10:30", kolkata)
                $0.startZone = zone
                $0.endZone = zone
            }).id
            let items = try await listed(tail, zone: kolkata)
            #expect(items.map { String(value($0, "start", "dateTime")!.prefix(16)) } == ["2043-05-06T10:30", "2043-05-07T10:30", "2043-05-08T10:30"])
            #expect(items.map { value($0, "summary") } == ["Moneta e2e line", "Moneta e2e line", "Moneta e2e own"])
        }
    }

    @Test func followingFromAnAllDayExceptionToTimedWithoutAnEndGivesTheSeriesLength() async throws {
        try await scoped {
            let event = try await series("Moneta e2e day to timed", start: "2044-06-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let first = try await ids(event.id)[0]
            _ = try await change(first, .this, edit { $0.allDay = true })
            let tail = try await change(first, .following, edit { $0.allDay = false; $0.start = at("2044-06-02 14:00", la) }).id
            let stored = try await google.event(tail)
            #expect(value(stored, "start", "dateTime") == "2044-06-02T14:00:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2044-06-02T15:00:00-07:00")
        }
    }

    @Test func followingFromATimedExceptionOfAnAllDaySeriesKeepsTheExceptionsZone() async throws {
        try await scoped {
            let event = try await series("Moneta e2e tokyo exception", start: "2044-08-20", rule: "RRULE:FREQ=DAILY;COUNT=5", allDay: true)
            let first = try await ids(event.id)[0]
            let zone = TimeZone(identifier: "Asia/Tokyo")
            _ = try await change(first, .this, edit {
                $0.allDay = false
                $0.start = at("2044-08-21 14:00", "Asia/Tokyo")
                $0.startZone = zone
                $0.endZone = zone
            })
            let tail = try await change(first, .following, edit { $0.title = "Moneta e2e tokyo tail" }).id
            let stored = try await google.event(tail, zone: "Asia/Tokyo")
            #expect(value(stored, "start", "dateTime") == "2044-08-21T14:00:00+09:00")
            #expect(value(stored, "start", "timeZone") == "Asia/Tokyo")
        }
    }

    @Test func followingFromAnEditedInstanceTakesItsOwnTextForTheWholeNewSeries() async throws {
        try await scoped {
            let event = try await series("Moneta e2e own text", start: "2045-01-20 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            _ = try await change(all[0], .this, edit { $0.description = "desc-edited"; $0.location = "loc-edited"; $0.title = "Moneta e2e title-edited" })
            _ = try await change(all[1], .this, edit { $0.title = "Moneta e2e next" })
            let tail = try await change(all[0], .following, edit { $0.start = at("2045-01-22 09:00", la) }).id
            let items = try await listed(tail)
            #expect(items.map { value($0, "description") } == Array(repeating: "desc-edited", count: 5))
            #expect(items.map { value($0, "location") } == Array(repeating: "loc-edited", count: 5))
            #expect(items.map { value($0, "summary")! } == Array(repeating: "Moneta e2e title-edited", count: 5))
        }
    }

    @Test func followingWithANewRuleFromTheFirstInstanceGivesEachExceptionOnePlace() async throws {
        try await scoped {
            let event = try await series("Moneta e2e collide", start: "2046-07-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            _ = try await change(all[1], .this, edit { $0.title = "Moneta e2e pos1-B" })
            _ = try await change(all[2], .this, edit { $0.title = "Moneta e2e slot-A" })
            let tail = try await change(all[0], .following, edit { $0.every = 2; $0.count = 3 }).id
            #expect(try await titles(tail) == ["Moneta e2e collide", "Moneta e2e slot-A", "Moneta e2e collide"])
        }
    }

    @Test func followingNeverCopiesAnotherInstancesExceptionOntoTheEditedInstance() async throws {
        try await scoped {
            let event = try await series("Moneta e2e first", start: "2046-08-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=4")
            let all = try await ids(event.id)
            _ = try await change(all[1], .this, edit { $0.title = "Moneta e2e exc1"; $0.start = at("2046-08-02 15:00", la) })
            let tail = try await change(all[0], .following, edit { $0.start = at("2046-08-02 09:00", la) }).id
            #expect(try await starts(tail, zone: la).first?.hasPrefix("2046-08-02T09:00") == true)
            #expect(try await titles(tail).filter { $0 == "Moneta e2e exc1" }.count == 1)
        }
    }

    @Test func movingAllToAnotherZoneAcrossDSTKeepsTheTargetWallClock() async throws {
        try await scoped {
            let london = TimeZone(identifier: "Europe/London")
            let event = try await series("Moneta e2e zone dst", start: "2046-03-08 09:00", rule: "RRULE:FREQ=DAILY;COUNT=8", zone: ny)
            let afterDST = try await ids(event.id)[5]
            _ = try await change(afterDST, .all, edit {
                $0.start = at("2046-03-13 09:00", "Europe/London")
                $0.startZone = london
                $0.endZone = london
            })
            let shown = try await starts(event.id, zone: "Europe/London")
            #expect(shown.first == "2046-03-08T09:00:00Z")
            #expect(shown[5] == "2046-03-13T09:00:00Z")
        }
    }

    @Test func followingLengthKeepsLaterExceptionStartColorAndReminders() async throws {
        try await scoped {
            let event = try await series("Moneta e2e length exc", start: "2052-06-03 09:00", rule: "RRULE:FREQ=DAILY;COUNT=8", zone: ny)
            let all = try await ids(event.id)
            _ = try await change(all[5], .this, edit { $0.start = at("2052-06-08 13:00", ny); $0.colorId = "5" })
            _ = try await change(all[6], .this, edit {
                $0.colorId = "7"
                $0.reminders = Event.Reminders(useDefault: false, overrides: [Reminder(argument: "popup:3")!])
            })
            let tail = try await change(all[2], .following, edit { $0.length = 120 }).id
            let items = try await listed(tail, zone: ny)
            #expect(items.count == 6)
            #expect(value(items[0], "start", "dateTime") == "2052-06-05T09:00:00-04:00")
            #expect(value(items[0], "end", "dateTime") == "2052-06-05T11:00:00-04:00")
            #expect(value(items[3], "start", "dateTime") == "2052-06-08T13:00:00-04:00")
            #expect(value(items[3], "end", "dateTime") == "2052-06-08T15:00:00-04:00")
            #expect(value(items[3], "colorId") == "5")
            #expect(value(items[4], "start", "dateTime") == "2052-06-09T09:00:00-04:00")
            #expect(value(items[4], "end", "dateTime") == "2052-06-09T11:00:00-04:00")
            #expect(value(items[4], "colorId") == "7")
            let reminders = items[4]["reminders"] as? Object
            #expect(reminders?["useDefault"] as? Bool == false)
            let overrides = reminders?["overrides"] as? [Object]
            #expect(overrides?.count == 1)
            #expect(overrides?.first?["method"] as? String == "popup")
            #expect(overrides?.first?["minutes"] as? Int == 3)
        }
    }

    @Test func followingFromAnOverriddenInstanceSeedsItsColorRemindersVisibilityAndAvailability() async throws {
        try await scoped {
            let event = try await series("Moneta e2e seed meta", start: "2052-07-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=4")
            let all = try await ids(event.id)
            _ = try await change(all[1], .this, edit {
                $0.colorId = "5"
                $0.reminders = Event.Reminders(useDefault: false, overrides: [Reminder(argument: "popup:3")!])
                $0.visibility = .private
                $0.availability = .free
            })
            let tail = try await change(all[1], .following, edit { $0.title = "Moneta e2e seed meta tail" }).id
            let stored = try await google.event(tail)
            #expect(value(stored, "colorId") == "5")
            #expect(value(stored, "visibility") == "private")
            #expect(value(stored, "transparency") == "transparent")
            let reminders = stored["reminders"] as? Object
            #expect(reminders?["useDefault"] as? Bool == false)
            let overrides = reminders?["overrides"] as? [Object]
            #expect(overrides?.count == 1)
            #expect(overrides?.first?["method"] as? String == "popup")
            #expect(overrides?.first?["minutes"] as? Int == 3)
        }
    }

    @Test func followingCountExcludesAnOffRuleFirstDate() async throws {
        try await scoped {
            let event = try await series("Moneta e2e off-rule split", start: "2052-09-03 09:00", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO,FR;COUNT=4")
            let all = try await ids(event.id)
            #expect(all.count == 5)
            let tail = try await change(all[2], .following, edit { $0.title = "Moneta e2e off-rule tail" }).id
            #expect(try await rules(event.id) == ["RRULE:FREQ=WEEKLY;UNTIL=20520909T155959Z;BYDAY=MO,FR"])
            #expect(try await dates(event.id) == ["2052-09-03", "2052-09-06"])
            #expect(try await rules(tail) == ["RRULE:FREQ=WEEKLY;COUNT=3;BYDAY=MO,FR"])
            #expect(try await dates(tail) == ["2052-09-09", "2052-09-13", "2052-09-16"])

            let second = try await series("Moneta e2e off-rule delete", start: "2052-09-03 11:00", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO,FR;COUNT=4")
            let secondIds = try await ids(second.id)
            try await google.moneta.deleteEvent(secondIds[2], in: testCalendar, scope: .following)
            #expect(try await rules(second.id) == ["RRULE:FREQ=WEEKLY;UNTIL=20520909T175959Z;BYDAY=MO,FR"])
            #expect(try await dates(second.id) == ["2052-09-03", "2052-09-06"])
            try await google.moneta.deleteEvent(secondIds[1], in: testCalendar, scope: .following)
            #expect(try await dates(second.id) == ["2052-09-03"])
        }
    }

    @Test func followingKeepsAnExceptionsEndZone() async throws {
        try await scoped {
            let event = try await series("Moneta e2e end zone", start: "2052-08-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let all = try await ids(event.id)
            _ = try await change(all[3], .this, edit { $0.endZone = TimeZone(identifier: ny) })
            let tail = try await change(all[1], .following, edit { $0.title = "Moneta e2e end zone tail" }).id
            let items = try await listed(tail)
            #expect(value(items[2], "end", "timeZone") == ny)
        }
    }

    @Test func followingDoesNotOverwriteLaterExceptionWithSeededTitle() async throws {
        try await scoped {
            let event = try await series("Moneta e2e seed keep", start: "2054-06-01 09:00", rule: "RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=4")
            let all = try await ids(event.id)
            _ = try await change(all[1], .this, edit { $0.title = "Moneta e2e A" })
            _ = try await change(all[2], .this, edit { $0.title = "Moneta e2e B" })
            let tail = try await change(all[1], .following, edit { $0.colorId = "5" }).id
            #expect(try await titles(tail) == ["Moneta e2e A", "Moneta e2e B", "Moneta e2e A"])
            #expect(try await listed(tail).map { value($0, "colorId") } == ["5", "5", "5"])
        }
    }

    @Test func followingSplitsBySetPosWithOffRuleStart() async throws {
        try await scoped {
            let event = try await series(
                "Moneta e2e setpos split", start: "2054-08-11 09:00", rule: "RRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=4")
            let all = try await ids(event.id)
            #expect(all.count == 5)
            let tail = try await change(all[2], .following, edit { $0.title = "Moneta e2e setpos tail" }).id
            #expect(try await dates(event.id) == ["2054-08-11", "2054-08-31"])
            #expect(try await dates(tail) == ["2054-09-30", "2054-10-30", "2054-11-30"])
            #expect(try await rules(tail) == ["RRULE:FREQ=MONTHLY;COUNT=3;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1"])
        }
    }

    @Test func allEndOnMovedInstanceMeasuresFromItsCurrentStart() async throws {
        try await scoped {
            let event = try await series("Moneta e2e moved all end", start: "2054-06-15 09:00", rule: "RRULE:FREQ=DAILY;COUNT=4")
            let all = try await ids(event.id)
            _ = try await change(all[2], .this, edit { $0.start = at("2054-06-17 10:00", la) })
            _ = try await change(all[2], .all, edit { $0.end = at("2054-06-17 11:30", la) })
            let items = try await listed(event.id, zone: la)
            #expect(value(items[0], "start", "dateTime") == "2054-06-15T09:00:00-07:00")
            #expect(value(items[0], "end", "dateTime") == "2054-06-15T10:30:00-07:00")
            #expect(value(items[2], "start", "dateTime") == "2054-06-17T10:00:00-07:00")
            #expect(value(items[2], "end", "dateTime") == "2054-06-17T11:30:00-07:00")
        }
    }

    @Test func followingLengthWithMeetAndLaterExceptionRefreshesMeetAndKeepsException() async throws {
        try await scoped {
            let event = try await series("Moneta e2e meet exc", start: "2054-07-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5") { $0.meet = true }
            let oldLink = try await google.event(event.id)["hangoutLink"] as? String
            #expect(oldLink?.hasPrefix("https://meet.google.com/") == true)
            let all = try await ids(event.id)
            _ = try await change(all[3], .this, edit { $0.title = "Moneta e2e own" })
            let tail = try await change(all[1], .following, edit { $0.length = 120 }).id
            let newLink = try await google.event(tail)["hangoutLink"] as? String
            #expect(newLink?.hasPrefix("https://meet.google.com/") == true)
            #expect(newLink != oldLink)
            let items = try await listed(tail)
            #expect(items.map { value($0, "summary") } == ["Moneta e2e meet exc", "Moneta e2e meet exc", "Moneta e2e own", "Moneta e2e meet exc"])
            #expect(items[2]["hangoutLink"] as? String == newLink)
        }
    }

    @Test func followingAtFirstSlotWithEmptyEditReturnsCalendar() async throws {
        try await scoped {
            let event = try await series("Moneta e2e first empty", start: "2054-07-10 09:00", rule: "RRULE:FREQ=DAILY;COUNT=3")
            let first = try await ids(event.id)[0]
            let result = try await change(first, .following, EventEdit())
            #expect(result.calendar == testCalendar)
        }
    }

    @Test func followingDropsExdatesBeforeTheSplitPoint() async throws {
        try await scoped {
            let event = try await series("Moneta e2e drop exdate", start: "2054-06-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=7")
            let all = try await ids(event.id)
            try await google.moneta.deleteEvent(all[2], in: testCalendar)
            try await google.moneta.deleteEvent(all[5], in: testCalendar)
            let first = try await change(all[1], .following, EventEdit()).id
            let second = try await change(try await ids(first)[2], .following, EventEdit()).id
            let secondRules = try await rules(second)
            #expect(countOf(secondRules) == 3)
            #expect(excludedDates(secondRules, in: TimeZone(identifier: la)!) == [at("2054-06-06 09:00", la)])
            #expect(try await dates(second) == ["2054-06-05", "2054-06-07"])
        }
    }

    @Test func followingCountOver730InstancesUsesOriginalCount() async throws {
        try await scoped {
            let event = try await series("Moneta e2e count 1000", start: "2056-01-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=1000")
            let tenth = try await ids(event.id)[9]
            let tail = try await change(tenth, .following, edit { $0.title = "Moneta e2e count 1000 tail" }).id
            #expect(countOf(try await rules(tail)) == 991)
        }
    }

    @Test func followingCountIgnoresStaleExdate() async throws {
        try await scoped {
            let event = try await series("Moneta e2e stale exdate", start: "2056-08-02 09:00", rule: "RRULE:FREQ=DAILY;COUNT=6")
            try await google.moneta.setRecurrence(
                ["RRULE:FREQ=DAILY;COUNT=6", "EXDATE;TZID=America/Los_Angeles:20560806T100000"], of: event, in: testCalendar)
            let aug5 = try await ids(event.id)[3]
            let tail = try await change(aug5, .following, edit { $0.title = "Moneta e2e stale tail" }).id
            #expect(countOf(try await rules(tail)) == 3)
            #expect(try await dates(tail) == ["2056-08-05", "2056-08-06", "2056-08-07"])
        }
    }

    @Test func allWithNewRepeatMovesStartToFirstMatchingDate() async throws {
        try await scoped {
            let zone = TimeZone(identifier: la)!
            let event = try await series("Moneta e2e new repeat", start: "2056-05-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=5")
            let wednesday = try await ids(event.id)[2]
            let rule = RepeatPreset.weekly.rule(starting: at("2056-05-03 09:00", la), in: zone)
            _ = try await change(wednesday, .all, edit { $0.recurrence = [rule]; $0.count = 3 })
            #expect(try await rules(event.id) == ["RRULE:FREQ=WEEKLY;COUNT=3;BYDAY=WE"])
            #expect(try await starts(event.id, zone: la) == [
                "2056-05-03T09:00:00-07:00", "2056-05-10T09:00:00-07:00", "2056-05-17T09:00:00-07:00",
            ])
        }
    }

    @Test func followingDeleteOnRdateOnlySeries() async throws {
        try await scoped {
            let zone = TimeZone(identifier: la)!
            let first = try await google.moneta.createEvent(
                in: testCalendar, edit { $0.title = "Moneta e2e rdate"; $0.start = at("2056-06-01 09:00", la); $0.startZone = zone })
            try await google.moneta.setRecurrence(
                ["RDATE;TZID=America/Los_Angeles:20560605T090000,20560610T090000"], of: first, in: testCalendar)
            let slot0 = try await ids(first.id)[0]
            try await google.moneta.deleteEvent(slot0, in: testCalendar, scope: .following)
            #expect(try await !exists(first.id))

            let second = try await google.moneta.createEvent(
                in: testCalendar, edit { $0.title = "Moneta e2e rdate cut"; $0.start = at("2056-06-01 11:00", la); $0.startZone = zone })
            try await google.moneta.setRecurrence(
                ["RDATE;TZID=America/Los_Angeles:20560605T110000,20560610T110000"], of: second, in: testCalendar)
            let slot1 = try await ids(second.id)[1]
            try await google.moneta.deleteEvent(slot1, in: testCalendar, scope: .following)
            #expect(try await exists(second.id))
            #expect(try await rules(second.id) == [])
            #expect(value(try await google.event(second.id), "start", "dateTime") == "2056-06-01T11:00:00-07:00")
        }
    }

    func pace() async throws {
        try await Task.sleep(for: .milliseconds(1100))
    }

    @Test func followingFromMovedInstanceTreatsSeededStartAsStartChange() async throws {
        try await scoped {
            try await pace()
            let event = try await series("Moneta e2e seeded start", start: "2061-03-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=4")
            let all = try await ids(event.id)
            try await pace()
            _ = try await change(all[1], .this, edit { $0.start = at("2061-03-03 09:00", la) })
            try await pace()
            _ = try await change(all[2], .this, edit { $0.start = at("2061-03-03 14:00", la); $0.location = "Room B" })
            try await pace()
            let tail = try await change(all[1], .following, edit { $0.title = "Moneta e2e seeded start tail" }).id
            #expect(try await starts(tail, zone: la) == [
                "2061-03-03T09:00:00-08:00", "2061-03-04T09:00:00-08:00", "2061-03-05T09:00:00-08:00",
            ])
        }
    }

    @Test func followingFromOffClockRdateKeepsItsClockAndSlot() async throws {
        try await scoped {
            let zone = TimeZone(identifier: la)!
            try await pace()
            let only = try await google.moneta.createEvent(
                in: testCalendar, edit { $0.title = "Moneta e2e rdate clock"; $0.start = at("2061-04-01 09:00", la); $0.startZone = zone })
            try await pace()
            try await google.moneta.setRecurrence(
                ["RDATE;TZID=America/Los_Angeles:20610405T140000,20610410T110000"], of: only, in: testCalendar)
            let onlySlots = try await ids(only.id)
            try await pace()
            let onlyTail = try await change(onlySlots[1], .following, edit { $0.title = "Moneta e2e rdate clock tail" }).id
            #expect(try await starts(onlyTail, zone: la) == ["2061-04-05T14:00:00-07:00", "2061-04-10T11:00:00-07:00"])

            try await pace()
            let mixed = try await series("Moneta e2e rrule rdate", start: "2061-04-15 09:00", rule: "RRULE:FREQ=DAILY;COUNT=4")
            try await pace()
            try await google.moneta.setRecurrence(
                ["RRULE:FREQ=DAILY;COUNT=4", "RDATE;TZID=America/Los_Angeles:20610416T140000"], of: mixed, in: testCalendar)
            let mixedSlots = try await ids(mixed.id)
            try await pace()
            let mixedTail = try await change(mixedSlots[2], .following, edit { $0.title = "Moneta e2e rrule rdate tail" }).id
            #expect(try await starts(mixedTail, zone: la) == [
                "2061-04-16T14:00:00-07:00", "2061-04-17T09:00:00-07:00", "2061-04-18T09:00:00-07:00",
            ])
        }
    }

    @Test func movingSeriesBySeveralDaysReconfirmsCoveredCancelledInstance() async throws {
        try await scoped {
            try await pace()
            let event = try await series("Moneta e2e reconfirm", start: "2061-05-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=6")
            let all = try await ids(event.id)
            try await pace()
            _ = try await change(all[3], .this, edit { $0.start = at("2061-05-09 09:00", la) })
            try await pace()
            try await google.moneta.deleteEvent(all[3], in: testCalendar)
            try await pace()
            _ = try await change(all[0], .all, edit { $0.start = at("2061-05-03 09:00", la) })
            #expect(try await dates(event.id) == ["2061-05-03", "2061-05-04", "2061-05-05", "2061-05-07", "2061-05-08"])
        }
    }

    @Test func followingOnByweekno53CountsEveryGoogleMonday() async throws {
        try await scoped {
            try await pace()
            let event = try await series("Moneta e2e wk53", start: "2063-01-05 09:00", rule: "RRULE:FREQ=YEARLY;BYWEEKNO=53;BYDAY=MO,SU;COUNT=4")
            let all = try await ids(event.id)
            try await pace()
            let tail = try await change(all[2], .following, edit { $0.title = "Moneta e2e wk53 tail" }).id
            #expect(try await dates(tail) == ["2064-12-29", "2065-12-28", "2068-12-31"])
        }
    }

    @Test func allWithByweekno53MovesStartToFirstGoogleMatch() async throws {
        try await scoped {
            try await pace()
            let event = try await series("Moneta e2e wk53 all", start: "2063-01-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=3")
            let all = try await ids(event.id)
            try await pace()
            _ = try await change(all[0], .all, edit { $0.recurrence = ["RRULE:FREQ=YEARLY;BYWEEKNO=53;COUNT=2"] })
            #expect(try await dates(event.id) == ["2063-12-31", "2064-12-29"])
        }
    }

    @Test func allWithUnmatchableRepeatFailsWithoutWriting() async throws {
        try await scoped {
            try await pace()
            let event = try await series("Moneta e2e unmatchable", start: "2063-01-05 09:00", rule: "RRULE:FREQ=DAILY;COUNT=3")
            let before = try await google.stable(event.id)
            let all = try await ids(event.id)
            await rejects(400, "invalid") {
                try await change(all[0], .all, edit { $0.recurrence = ["RRULE:FREQ=YEARLY;BYMONTH=12;BYWEEKNO=1;BYDAY=MO,TU,WE"] })
            }
            #expect(try await google.stable(event.id) == before)
        }
    }

    @Test func differentialRuleCorpusMatchesGoogleInstances() async throws {
        try await scoped {
            let zone = TimeZone(identifier: la)!
            let placement = Placement(start: at("2063-01-05 09:00", la), zone: zone, allDay: false)
            let decoder = ISO8601DateFormatter()
            let corpus = [
                "RRULE:FREQ=DAILY;COUNT=5",
                "RRULE:FREQ=DAILY;INTERVAL=3;COUNT=4",
                "RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=5",
                "RRULE:FREQ=WEEKLY;INTERVAL=2;WKST=SU;BYDAY=SU,TU;COUNT=4",
                "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=2,-1;COUNT=4",
                "RRULE:FREQ=MONTHLY;BYMONTHDAY=15;COUNT=4",
                "RRULE:FREQ=MONTHLY;BYMONTHDAY=-1;COUNT=4",
                "RRULE:FREQ=MONTHLY;INTERVAL=2;BYDAY=2TU;COUNT=4",
                "RRULE:FREQ=MONTHLY;BYDAY=-1FR;COUNT=4",
                "RRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=4",
                "RRULE:FREQ=MONTHLY;UNTIL=20630601T000000Z;BYMONTHDAY=10",
                "RRULE:FREQ=YEARLY;COUNT=3",
                "RRULE:FREQ=YEARLY;INTERVAL=2;BYMONTH=3;BYMONTHDAY=15;COUNT=3",
                "RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=4TH;COUNT=3",
                "RRULE:FREQ=YEARLY;BYDAY=20MO;COUNT=3",
                "RRULE:FREQ=YEARLY;BYDAY=-1FR;COUNT=3",
                "RRULE:FREQ=YEARLY;BYYEARDAY=100,200;COUNT=4",
                "RRULE:FREQ=YEARLY;BYYEARDAY=-1;COUNT=3",
                "RRULE:FREQ=YEARLY;BYWEEKNO=20;BYDAY=FR;WKST=MO;COUNT=3",
                "RRULE:FREQ=YEARLY;BYWEEKNO=53;BYDAY=MO,SU;COUNT=4",
                "RRULE:FREQ=YEARLY;BYWEEKNO=53;COUNT=4",
                "RRULE:FREQ=YEARLY;BYWEEKNO=53;WKST=SU;BYDAY=SU,MO;COUNT=4",
                "RRULE:FREQ=YEARLY;BYWEEKNO=1;BYDAY=MO,TU,WE;COUNT=6",
                "RRULE:FREQ=YEARLY;BYMONTH=12;BYWEEKNO=1;BYDAY=MO,TU,WE;COUNT=4",
                "RRULE:FREQ=YEARLY;BYWEEKNO=-1;BYDAY=MO;COUNT=4",
                "RRULE:FREQ=YEARLY;BYWEEKNO=-53;BYDAY=FR;COUNT=2",
                "RRULE:FREQ=YEARLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=2",
            ]
            for rule in corpus {
                try await pace()
                let event = try await series("Moneta e2e corpus", start: "2063-01-05 09:00", rule: rule)
                let rawInstances = try await listed(event.id)
                let instants = rawInstances.compactMap { value($0, "originalStartTime", "dateTime").flatMap { decoder.date(from: $0) } }
                let expectedCount = countOf([rule])
                let offRuleStart = expectedCount.map { instants.count == $0 + 1 || (instants.count == 1 && !onRule(rule, instants[0], from: placement)) }
                    ?? (instants.count > 1 && !onRule(rule, instants[0], from: placement))
                let googleOnRule = offRuleStart ? Array(instants.dropFirst()) : instants
                var ruleEdit = EventEdit()
                ruleEdit.recurrence = [rule]
                if googleOnRule.isEmpty {
                    #expect(throws: HTTPError.self) {
                        _ = try editRules(["RRULE:FREQ=DAILY"], from: placement, to: placement, ruleEdit)
                    }
                } else {
                    let planned = try editRules(["RRULE:FREQ=DAILY"], from: placement, to: placement, ruleEdit)
                    #expect(planned.start == googleOnRule[0], "first match mismatch for \(rule)")
                    #expect(googleOnRule.allSatisfy { onRule(rule, $0, from: placement) }, "onRule mismatch for \(rule)")
                    let splitIndex = min(2, instants.count - 1)
                    let splitAt = instants[splitIndex]
                    let monetaBefore = instants.filter { $0 < splitAt && onRule(rule, $0, from: placement) }.count
                    let googleBefore = googleOnRule.filter { $0 < splitAt }.count
                    #expect(monetaBefore == googleBefore, "before count mismatch for \(rule)")
                }
                try await pace()
                _ = try await google.call("DELETE", google.eventPath(event.id) + "?sendUpdates=none")
            }
        }
    }
}
