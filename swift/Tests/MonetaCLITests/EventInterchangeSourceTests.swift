import Foundation
@testable import MonetaCLI
import MonetaCore
import Testing

struct EventInterchangeSourceTests {
    private let calendar = CalendarID(account: AccountID("acct")!, remote: "primary")
    private let zone = TimeZone(identifier: "Europe/Zurich")!

    private func file(_ name: String, _ contents: String) throws -> String {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    @Test func `a csv file is read with the calendar zone and reports the bad row by position`() throws {
        let path = try file("events.csv", "Subject,Start Date,Start Time\nLunch,2026-12-10,12:00\nBroken,nope,12:00\n")

        let source = try InterchangeSource(path: path)
        let report = try source.decode(calendar: calendar, zone: zone)

        #expect(report.events.map(\.draft.title) == ["Lunch"])
        #expect(report.skipped.map { source.place($0.position) } == ["row 3"])
    }

    @Test func `an ics file is decoded whatever the case of its extension`() throws {
        let text = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:abc\r\nDTSTART;VALUE=DATE:20261210\r\nSUMMARY:Holiday\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        let source = try InterchangeSource(path: try file("holiday.ICS", text))

        let report = try source.decode(calendar: calendar, zone: zone)

        #expect(report.events.map(\.draft.title) == ["Holiday"])
    }

    @Test func `a file over the size limit is refused`() throws {
        let path = try file("big.csv", String(repeating: "a", count: ImportReport.maximumInputBytes + 1))

        #expect(throws: (any Error).self) { try InterchangeSource(path: path) }
    }

    @Test func `a file that is not ics or csv is refused`() throws {
        let path = try file("events.txt", "x")

        #expect(throws: (any Error).self) { try InterchangeSource(path: path) }
    }

    @Test func `a csv without the required headers is refused`() throws {
        let source = try InterchangeSource(path: try file("events.csv", "Title,Day\nx,y\n"))

        #expect(throws: (any Error).self) { try source.decode(calendar: calendar, zone: zone) }
    }
}
