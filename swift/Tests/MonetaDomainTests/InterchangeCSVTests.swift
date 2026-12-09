import Foundation
import MonetaDomain
import Testing

struct InterchangeCSVTests {
    private let header = "Subject,Start Date,Start Time,End Date,End Time,All Day Event,Description,Location,Private"

    private func decode(_ rows: String...) throws -> ImportReport {
        try CSVEventCodec.decode(([header] + rows).joined(separator: "\n"), calendar: interchangeCalendar, zone: Zones.newYork)
    }

    @Test func `quoted fields keep commas doubled quotes and newlines`() throws {
        let report = try decode(#"Lunch,03/02/2026,12:00 PM,03/02/2026,1:30 PM,False,"Bring ""snacks"", drinks"# + "\n" + #"and chairs","Cafe, Main St",True"#)
        let draft = try #require(report.events.first?.draft)
        #expect(draft.title == "Lunch")
        #expect(draft.notes == "Bring \"snacks\", drinks\nand chairs")
        #expect(draft.location == "Cafe, Main St")
        #expect(draft.visibility == .private)
        #expect(draft.time == (try timedTime("2026-03-02 12:00", hours: 1.5, in: Zones.newYork)))
    }

    @Test(arguments: [
        ("03/02/2026", "2:30 PM", "2026-03-02 14:30"),
        ("2026-03-02", "14:30", "2026-03-02 14:30"),
        ("3/2/2026", "12:05 AM", "2026-03-02 00:05"),
        ("2026-03-02", "12:00PM", "2026-03-02 12:00"),
    ])
    func `date and time formats resolve in the given zone`(date: String, time: String, expected: String) throws {
        let report = try decode("Meet,\(date),\(time),,,,,,")
        let draft = try #require(report.events.first?.draft)
        #expect(draft.time == (try timedTime(expected, in: Zones.newYork)))
    }

    @Test func `all-day rows treat the end date as inclusive`() throws {
        let report = try decode("Trip,2026-07-01,,2026-07-03,,True,,,", "Birthday,07/09/2026,,,,,,,")
        #expect(report.events[0].draft.time == (try allDayTime("2026-07-01", days: 3)))
        #expect(report.events[1].draft.time == (try allDayTime("2026-07-09")))
    }

    @Test func `a missing required header is a typed error`() {
        #expect(throws: InterchangeError.missingHeader("Start Date")) {
            try CSVEventCodec.decode("Subject,Location\nHi,Home", calendar: interchangeCalendar, zone: .gmt)
        }
        #expect(throws: InterchangeError.missingHeader("Subject")) {
            try CSVEventCodec.decode("Start Date\n2026-01-01", calendar: interchangeCalendar, zone: .gmt)
        }
    }

    @Test func `bad rows are reported with their row numbers and good rows still import`() throws {
        let report = try decode(
            "Good,2026-03-02,10:00,,,,,,",
            ",2026-03-03,10:00,,,,,,",
            "Bad date,13/45/2026,10:00,,,,,,",
            "Backwards,2026-03-04,10:00,2026-03-04,09:00,,,,",
            "Bad time,2026-03-05,25:99,,,,,,"
        )
        #expect(report.events.map(\.draft.title) == ["Good"])
        #expect(report.skipped.map(\.position) == [3, 4, 5, 6])
        #expect(report.skipped[0].reason == .missingField("Subject"))
        #expect(report.skipped[1].reason == .invalidValue(field: "Start Date", value: "13/45/2026"))
        #expect(report.skipped[2].reason == .domain(.endNotAfterStart))
        #expect(report.skipped[3].reason == .invalidValue(field: "Start Time", value: "25:99"))
    }

    @Test func `an open quote and oversized input are typed errors`() {
        #expect(throws: InterchangeError.unterminatedQuote(row: 2)) {
            try CSVEventCodec.decode("Subject,Start Date\n\"oops,2026-01-01", calendar: interchangeCalendar, zone: .gmt)
        }
        #expect(throws: InterchangeError.self) {
            try CSVEventCodec.decode(String(repeating: "x", count: ImportReport.maximumInputBytes + 1), calendar: interchangeCalendar, zone: .gmt)
        }
    }
}
