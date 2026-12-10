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

    func path(_ id: String) -> String {
        "calendars/\(google.moneta.segment(testCalendar))/events/\(google.moneta.segment(id))"
    }

    func raw(_ id: String) async throws -> Object {
        try await google.get(path(id))
    }

    func rules(_ id: String) async throws -> [String] {
        try await raw(id)["recurrence"] as? [String] ?? []
    }

    func listed(_ series: String, deleted: Bool = false, zone: String? = nil) async throws -> [Object] {
        var query = "?maxResults=250&showDeleted=\(deleted)"
        if let zone { query += "&timeZone=\(google.moneta.segment(zone))" }
        return try await google.items(path(series) + "/instances" + query).sorted { value($0, "id")! < value($1, "id")! }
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
        let reply = try await google.call("GET", path(id))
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
        let window = "?timeMin=2031-01-01T00:00:00Z&timeMax=2032-01-01T00:00:00Z&maxResults=2500"
        for event in (try? await google.items("calendars/\(google.moneta.segment(testCalendar))/events" + window)) ?? [] {
            guard value(event, "summary")?.hasPrefix("Moneta e2e") == true, event["recurringEventId"] == nil else { continue }
            _ = try? await google.call("DELETE", path(value(event, "id")!) + "?sendUpdates=none")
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
            let before = try await stable(listed(event.id) + [raw(event.id)])
            let moved = try await change(instance, .this, edit { $0.start = at("2031-01-15 14:15", la) })
            #expect(moved.id == instance)
            let forward = try await starts(event.id, zone: la)
            #expect(forward[1] == "2031-01-15T14:15:00-08:00")
            let restored = try await change(instance, .this, edit { $0.start = at("2031-01-13 09:00", la) })
            #expect(restored.id == instance)
            let after = try await stable(listed(event.id) + [raw(event.id)])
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
            #expect(value(try await raw(event.id), "end", "dateTime") == "2031-01-07T11:30:00-08:00")
        }
    }

    @Test func draggingAnEdgeOfAllChangesOnlyTheStartOrTheEnd() async throws {
        try await scoped {
            let event = try await series("Moneta e2e all edge", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=3")
            let second = try await ids(event.id)[1]
            _ = try await change(second, .all, edit { $0.end = at("2031-01-07 11:00", la) })
            let stored = try await raw(event.id)
            #expect(value(stored, "start", "dateTime") == "2031-01-06T09:00:00-08:00")
            #expect(value(stored, "end", "dateTime") == "2031-01-06T11:00:00-08:00")
            _ = try await change(second, .all, edit { $0.start = at("2031-01-07 08:00", la); $0.keepEnd = true })
            let resized = try await raw(event.id)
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
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;COUNT=2"])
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
            let stored = try await raw(tailId)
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

    @Test func followingTwiceOnTheSameSeriesKeepsEveryDateOnce() async throws {
        try await scoped {
            let event = try await series("Moneta e2e twice", start: "2031-01-06 09:00", rule: "RRULE:FREQ=DAILY;COUNT=10")
            let first = try await ids(event.id)[3]
            let second = try await change(first, .following, edit { $0.title = "Moneta e2e twice B" }).id
            let third = try await change(try await ids(second)[3], .following, edit { $0.title = "Moneta e2e twice C" }).id
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;COUNT=3"])
            #expect(try await rules(second) == ["RRULE:FREQ=DAILY;COUNT=3"])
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
            #expect(value(try await raw(event.id), "start", "timeZone") == ny)

            let split = try await ids(event.id)[3]
            let tailId = try await change(split, .following, EventEdit()).id
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;COUNT=3"])
            #expect(value(try await raw(tailId), "start", "timeZone") == ny)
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
            let stored = try await raw(event.id)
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
            #expect(try await rules(event.id) == ["RRULE:FREQ=MONTHLY;COUNT=2;BYMONTHDAY=31"])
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
            #expect(try await rules(counted.id) == ["RRULE:FREQ=DAILY;COUNT=2"])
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
            #expect(value(try await raw(event.id), "summary") == "Moneta e2e whole")
        }
    }

    @Test func exceptionsAfterTheSplitAreNotCarriedToTheNewSeries() async throws {
        try await scoped {
            let event = try await series("Moneta e2e drop", start: "2031-01-06 09:00", rule: "RRULE:FREQ=WEEKLY;COUNT=6")
            let fifth = try await ids(event.id)[4]
            _ = try await change(fifth, .this, edit { $0.title = "Moneta e2e exception" })
            let tailId = try await change(try await ids(event.id)[2], .following, EventEdit()).id
            #expect(try await titles(tailId) == Array(repeating: "Moneta e2e drop", count: 4))
            #expect(try await exists(fifth) == false)
            #expect(try await starts(event.id).count == 2)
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
            #expect(value(try await raw(event.id), "start", "dateTime") == "2031-01-07T09:00:00-08:00")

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
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;COUNT=2"])
            #expect(try await rules(single.id) == [])
            #expect(value(try await raw(single.id), "start", "dateTime") == "2031-01-08T09:00:00-08:00")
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
            #expect(value(try await raw(moved.id), "start", "timeZone") == kolkata)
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
            #expect(try await rules(event.id) == ["RRULE:FREQ=DAILY;COUNT=2"])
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
            let before = try await stable(listed(event.id) + [raw(event.id)])
            let weekly = RepeatPreset.weekly.rule(starting: at("2031-01-07 09:00", la), in: TimeZone(identifier: la)!)
            await rejects(400) { try await change(try await ids(event.id)[1], .this, edit { $0.recurrence = [weekly]; $0.count = 2 }) }
            #expect(try await stable(listed(event.id) + [raw(event.id)]) == before)
        }
    }

    @Test func aRepeatChangeOfAllMovesTheSeriesStartToTheFirstDateTheNewRuleHits() async throws {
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

    @Test func aYearlyRepeatOfAllStartsOnTheDateOfTheEditedInstance() async throws {
        try await scoped {
            let event = try await series("Moneta e2e yearly", start: "2031-01-01 09:00", rule: "RRULE:FREQ=DAILY;COUNT=10")
            _ = try await change(try await ids(event.id)[4], .all, edit { $0.recurrence = ["RRULE:FREQ=YEARLY;COUNT=3"] })
            #expect(try await dates(event.id) == ["2031-01-05", "2032-01-05", "2033-01-05"])
        }
    }

    @Test func rawRulesWithMonthsAndNegativeDaysMoveTheStartToTheirFirstDate() async throws {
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
            let before = try await stable(listed(event.id) + [raw(event.id)])
            await rejects(400) { try await change(try await ids(event.id)[0], .all, edit { $0.start = at("2031-02-01 09:00", la) }) }
            #expect(try await stable(listed(event.id) + [raw(event.id)]) == before)
        }
    }
}
