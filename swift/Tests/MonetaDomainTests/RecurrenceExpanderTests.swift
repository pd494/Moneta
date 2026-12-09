import Foundation
import MonetaDomain
import Testing

struct RecurrenceExpanderTests {
    let newYork = Zones.newYork
    let wholeYear: (TimeZone) -> DateInterval = { window("2026-01-01 00:00", "2028-01-01 00:00", in: $0) }

    @Test func `weekly on Tuesday and Friday stops after five occurrences`() throws {
        let series = try series("FREQ=WEEKLY;COUNT=5;BYDAY=TU,FR", first: timedTime("2026-03-03 09:00", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: wholeYear(newYork))
        #expect(startTexts(occurrences, in: newYork) == [
            "2026-03-03 09:00", "2026-03-06 09:00", "2026-03-10 09:00", "2026-03-13 09:00", "2026-03-17 09:00",
        ])
    }

    @Test func `monthly on the second Tuesday`() throws {
        let series = try series("FREQ=MONTHLY;COUNT=4;BYDAY=2TU", first: timedTime("2026-01-13 09:00", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: wholeYear(newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-01-13 09:00", "2026-02-10 09:00", "2026-03-10 09:00", "2026-04-14 09:00"])
    }

    @Test func `monthly on the last Friday`() throws {
        let series = try series("FREQ=MONTHLY;COUNT=4;BYDAY=-1FR", first: timedTime("2026-01-30 09:00", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: wholeYear(newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-01-30 09:00", "2026-02-27 09:00", "2026-03-27 09:00", "2026-04-24 09:00"])
    }

    @Test func `yearly on the last day of February follows leap years`() throws {
        let series = try series("FREQ=YEARLY;COUNT=4;BYMONTH=2;BYMONTHDAY=-1", first: timedTime("2024-02-29 09:00", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: window("2024-01-01 00:00", "2030-01-01 00:00", in: newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2024-02-29 09:00", "2025-02-28 09:00", "2026-02-28 09:00", "2027-02-28 09:00"])
    }

    @Test func `yearly on February 29 skips years without that day`() throws {
        let series = try series("FREQ=YEARLY;COUNT=3", first: timedTime("2024-02-29 09:00", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: window("2024-01-01 00:00", "2040-01-01 00:00", in: newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2024-02-29 09:00", "2028-02-29 09:00", "2032-02-29 09:00"])
    }

    @Test func `monthly on the 31st skips short months`() throws {
        let series = try series("FREQ=MONTHLY;COUNT=4", first: timedTime("2026-01-31 09:00", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: wholeYear(newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-01-31 09:00", "2026-03-31 09:00", "2026-05-31 09:00", "2026-07-31 09:00"])
    }

    @Test(arguments: [
        (Zones.newYork, "2026-03-06 09:00", "2026-03-10 00:00"),
        (Zones.newYork, "2026-10-30 09:00", "2026-11-03 00:00"),
        (Zones.zurich, "2026-03-27 09:00", "2026-03-31 00:00"),
        (Zones.zurich, "2026-10-23 09:00", "2026-10-27 00:00"),
    ])
    func `a daily morning event stays at the same local time across a DST change`(zone: TimeZone, first: String, until: String) throws {
        let series = try series("FREQ=DAILY;COUNT=4", first: timedTime(first, in: zone), zone: zone)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: window(first, until, in: zone))
        let times = startTexts(occurrences, in: zone).map { String($0.suffix(5)) }
        #expect(occurrences.count == 4)
        #expect(times == Array(repeating: "09:00", count: 4))
        let offsets = Set(occurrences.compactMap { occurrence -> Int? in
            guard case .timed(let range) = occurrence.time else { return nil }
            return zone.secondsFromGMT(for: range.start)
        })
        #expect(offsets.count == 2)
    }

    @Test func `an occurrence keeps its length across spring forward`() throws {
        let series = try series("FREQ=DAILY;COUNT=3", first: timedTime("2026-03-07 09:00", hours: 2, in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: window("2026-03-07 00:00", "2026-03-12 00:00", in: newYork))
        for occurrence in occurrences {
            guard case .timed(let range) = occurrence.time else { Issue.record("expected a timed occurrence"); continue }
            #expect(range.end.timeIntervalSince(range.start) == 7200)
        }
    }

    @Test func `a time inside the spring-forward gap moves to the first valid time after it`() throws {
        let series = try series("FREQ=DAILY;COUNT=3", first: timedTime("2026-03-07 02:30", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: window("2026-03-07 00:00", "2026-03-12 00:00", in: newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-03-07 02:30", "2026-03-08 03:30", "2026-03-09 02:30"])
    }

    @Test func `a time repeated by fall back occurs once at its first instance`() throws {
        let series = try series("FREQ=DAILY;COUNT=3", first: timedTime("2026-10-31 01:30", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: window("2026-10-31 00:00", "2026-11-05 00:00", in: newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-10-31 01:30", "2026-11-01 01:30", "2026-11-02 01:30"])
        guard case .timed(let range) = occurrences[1].time else { Issue.record("expected a timed occurrence"); return }
        #expect(newYork.isDaylightSavingTime(for: range.start))
    }

    @Test func `an all-day series expands by calendar dates across DST`() throws {
        let series = try series("FREQ=DAILY;COUNT=4", first: allDayTime("2026-03-07"), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: wholeYear(newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-03-07", "2026-03-08", "2026-03-09", "2026-03-10"])
        for occurrence in occurrences {
            guard case .allDay(let range) = occurrence.time else { Issue.record("expected an all-day occurrence"); continue }
            #expect(range.dayCount == 1)
        }
    }

    @Test func `a multi-day all-day series keeps its length`() throws {
        let series = try series("FREQ=WEEKLY;COUNT=3", first: allDayTime("2026-03-06", days: 3), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: wholeYear(newYork))
        let lengths = occurrences.compactMap { occurrence -> Int? in
            guard case .allDay(let range) = occurrence.time else { return nil }
            return range.dayCount
        }
        #expect(startTexts(occurrences, in: newYork) == ["2026-03-06", "2026-03-13", "2026-03-20"])
        #expect(lengths == [3, 3, 3])
    }

    @Test func `an occurrence that began before the window but ends inside it is included`() throws {
        let series = try series("FREQ=DAILY", first: timedTime("2026-03-02 22:00", hours: 4, in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: window("2026-03-05 00:00", "2026-03-05 12:00", in: newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-03-04 22:00"])
    }

    @Test func `until includes an occurrence that starts exactly at the limit`() throws {
        let timed = try series("FREQ=DAILY;UNTIL=20260305T140000Z", first: timedTime("2026-03-03 09:00", in: newYork), zone: newYork)
        let timedStarts = startTexts(RecurrenceExpander.occurrences(of: timed, in: wholeYear(newYork)), in: newYork)
        #expect(timedStarts == ["2026-03-03 09:00", "2026-03-04 09:00", "2026-03-05 09:00"])

        let allDay = try series("FREQ=DAILY;UNTIL=20260305", first: allDayTime("2026-03-03"), zone: newYork)
        let allDayStarts = startTexts(RecurrenceExpander.occurrences(of: allDay, in: wholeYear(newYork)), in: newYork)
        #expect(allDayStarts == ["2026-03-03", "2026-03-04", "2026-03-05"])
    }

    @Test func `exdate removes an occurrence and rdate adds one`() throws {
        let series = try series(
            "FREQ=WEEKLY;COUNT=4",
            first: timedTime("2026-03-02 09:00", in: newYork),
            zone: newYork,
            extra: ["EXDATE;TZID=America/New_York:20260309T090000", "RDATE;TZID=America/New_York:20260311T150000"]
        )
        let occurrences = RecurrenceExpander.occurrences(of: series, in: wholeYear(newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-03-02 09:00", "2026-03-11 15:00", "2026-03-16 09:00", "2026-03-23 09:00"])
    }

    @Test func `all-day exdate and rdate work on civil dates`() throws {
        let series = try series(
            "FREQ=DAILY;COUNT=3",
            first: allDayTime("2026-03-02"),
            zone: newYork,
            extra: ["EXDATE;VALUE=DATE:20260303", "RDATE;VALUE=DATE:20260310"]
        )
        let occurrences = RecurrenceExpander.occurrences(of: series, in: wholeYear(newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-03-02", "2026-03-04", "2026-03-10"])
    }

    @Test func `each occurrence carries the series id and its original start`() throws {
        let series = try series("FREQ=DAILY;COUNT=2", first: timedTime("2026-03-02 09:00", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: wholeYear(newYork))
        let second = localDate("2026-03-03 09:00", in: newYork)
        #expect(occurrences.map(\.key.series) == [series.id, series.id])
        #expect(occurrences.last?.key.originalStart == .instant(second))
    }

    @Test func `a cancelled exception hides its occurrence`() throws {
        let series = try series("FREQ=DAILY;COUNT=3", first: timedTime("2026-03-02 09:00", in: newYork), zone: newYork)
        let cancelled = OriginalStart.instant(localDate("2026-03-03 09:00", in: newYork))
        let occurrences = RecurrenceExpander.occurrences(of: series, overrides: [cancelled: .cancelled], in: wholeYear(newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-03-02 09:00", "2026-03-04 09:00"])
    }

    @Test func `an edited exception replaces the occurrence time`() throws {
        let series = try series("FREQ=DAILY;COUNT=3", first: timedTime("2026-03-02 09:00", in: newYork), zone: newYork)
        let original = OriginalStart.instant(localDate("2026-03-03 09:00", in: newYork))
        let moved = try timedTime("2026-03-03 16:00", in: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, overrides: [original: .takesPlace(moved)], in: wholeYear(newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2026-03-02 09:00", "2026-03-03 16:00", "2026-03-04 09:00"])
        #expect(occurrences[1].key.originalStart == original)
        #expect(occurrences[1].time == moved)
    }

    @Test func `a moved exception appears at its new time even outside the rule dates`() throws {
        let series = try series("FREQ=DAILY;COUNT=3", first: timedTime("2026-03-02 09:00", in: newYork), zone: newYork)
        let original = OriginalStart.instant(localDate("2026-03-03 09:00", in: newYork))
        let farLater = try timedTime("2026-06-15 10:00", in: newYork)
        let overrides: [OriginalStart: OccurrenceOverride] = [original: .takesPlace(farLater)]

        let inJune = RecurrenceExpander.occurrences(of: series, overrides: overrides, in: window("2026-06-14 00:00", "2026-06-16 00:00", in: newYork))
        #expect(startTexts(inJune, in: newYork) == ["2026-06-15 10:00"])
        #expect(inJune.first?.key.originalStart == original)

        let inMarch = RecurrenceExpander.occurrences(of: series, overrides: overrides, in: window("2026-03-01 00:00", "2026-03-10 00:00", in: newYork))
        #expect(startTexts(inMarch, in: newYork) == ["2026-03-02 09:00", "2026-03-04 09:00"])
    }

    @Test func `a moved exception whose original start was outside the window still shows inside it`() throws {
        let series = try series("FREQ=DAILY;COUNT=10", first: timedTime("2026-03-02 09:00", in: newYork), zone: newYork)
        let original = OriginalStart.instant(localDate("2026-03-02 09:00", in: newYork))
        let moved = try timedTime("2026-03-08 12:00", in: newYork)
        let occurrences = RecurrenceExpander.occurrences(
            of: series,
            overrides: [original: .takesPlace(moved)],
            in: window("2026-03-08 00:00", "2026-03-09 00:00", in: newYork)
        )
        #expect(startTexts(occurrences, in: newYork) == ["2026-03-08 09:00", "2026-03-08 12:00"])
    }

    @Test func `occurrences are capped at 730`() throws {
        let series = try series("FREQ=DAILY", first: timedTime("2026-01-01 09:00", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: window("2026-01-01 00:00", "2031-01-01 00:00", in: newYork))
        #expect(occurrences.count == RecurrenceExpander.maximumOccurrences)
        #expect(RecurrenceExpander.maximumOccurrences == 730)
        #expect(startTexts([occurrences[0]], in: newYork) == ["2026-01-01 09:00"])
        #expect(startTexts([occurrences[729]], in: newYork) == ["2027-12-31 09:00"])
    }

    @Test func `a counted series is counted from its first occurrence, not from the window`() throws {
        let series = try series("FREQ=DAILY;COUNT=3", first: timedTime("2026-03-02 09:00", in: newYork), zone: newYork)
        let late = RecurrenceExpander.occurrences(of: series, in: window("2026-06-01 00:00", "2026-06-30 00:00", in: newYork))
        let partial = RecurrenceExpander.occurrences(of: series, in: window("2026-03-03 00:00", "2026-03-30 00:00", in: newYork))
        #expect(late.isEmpty)
        #expect(startTexts(partial, in: newYork) == ["2026-03-03 09:00", "2026-03-04 09:00"])
    }

    @Test func `a far-future window of an open series returns its occurrences without walking the whole range`() throws {
        let series = try series("FREQ=WEEKLY;BYDAY=MO", first: timedTime("2026-03-02 09:00", in: newYork), zone: newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: window("2030-01-01 00:00", "2030-01-15 00:00", in: newYork))
        #expect(startTexts(occurrences, in: newYork) == ["2030-01-07 09:00", "2030-01-14 09:00"])
    }

    @Test func `the series end for a count is the end of its last occurrence`() throws {
        let series = try series("FREQ=WEEKLY;COUNT=3", first: timedTime("2026-03-02 09:00", hours: 2, in: newYork), zone: newYork)
        #expect(RecurrenceExpander.seriesEnd(of: series) == localDate("2026-03-16 11:00", in: newYork))
    }

    @Test func `the series end for an until is the end of the last occurrence at or before it`() throws {
        let series = try series("FREQ=DAILY;UNTIL=20260305T140000Z", first: timedTime("2026-03-03 09:00", in: newYork), zone: newYork)
        #expect(RecurrenceExpander.seriesEnd(of: series) == localDate("2026-03-05 10:00", in: newYork))
    }

    @Test func `the series end of an all-day series is the start of the day after its last day`() throws {
        let series = try series("FREQ=DAILY;COUNT=3", first: allDayTime("2026-03-07"), zone: newYork)
        #expect(RecurrenceExpander.seriesEnd(of: series) == localDate("2026-03-10 00:00", in: newYork))
    }

    @Test func `an open-ended series has no end`() throws {
        let series = try series("FREQ=DAILY", first: timedTime("2026-03-02 09:00", in: newYork), zone: newYork)
        #expect(RecurrenceExpander.seriesEnd(of: series) == nil)
    }

    @Test func `the series end ignores an excluded last occurrence and counts a later rdate`() throws {
        let excluded = try series(
            "FREQ=DAILY;COUNT=3",
            first: timedTime("2026-03-02 09:00", in: newYork),
            zone: newYork,
            extra: ["EXDATE;TZID=America/New_York:20260304T090000"]
        )
        #expect(RecurrenceExpander.seriesEnd(of: excluded) == localDate("2026-03-03 10:00", in: newYork))

        let added = try series(
            "FREQ=DAILY;COUNT=3",
            first: timedTime("2026-03-02 09:00", in: newYork),
            zone: newYork,
            extra: ["RDATE;TZID=America/New_York:20260320T090000"]
        )
        #expect(RecurrenceExpander.seriesEnd(of: added) == localDate("2026-03-20 10:00", in: newYork))
    }

    @Test func `a series of only rdates ends at the last one`() throws {
        let first = try timedTime("2026-03-02 09:00", in: newYork)
        let recurrence = try RFC5545.parse(["RDATE;TZID=America/New_York:20260310T090000"], start: first)
        let series = RecurringSeries(id: .generate(), first: first, recurrence: recurrence, zone: newYork)
        #expect(RecurrenceExpander.seriesEnd(of: series) == localDate("2026-03-10 10:00", in: newYork))
    }
}
