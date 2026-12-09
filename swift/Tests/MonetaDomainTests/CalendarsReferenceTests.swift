import Testing
@testable import MonetaDomain

struct CalendarsReferenceTests {
    private static let account = AccountID("fake")!

    private static func calendar(_ remote: String, _ name: String, primary: Bool = false) -> CalendarEntry {
        CalendarEntry(
            id: CalendarID(account: account, remote: remote), name: name, timeZone: .gmt,
            access: .owner, isPrimary: primary
        )
    }

    private let calendars = [
        calendar("primary", "Primary", primary: true),
        calendar("a1", "Work"),
        calendar("a2", "Home"),
        calendar("a3", "home"),
    ]

    @Test func `no reference and the word primary both pick the primary calendar`() throws {
        #expect(try calendars.resolving(nil).id.remote == "primary")
        #expect(try calendars.resolving("PRIMARY").id.remote == "primary")
    }

    @Test func `an id matches exactly and a unique name matches without regard to case`() throws {
        #expect(try calendars.resolving("a2").name == "Home")
        #expect(try calendars.resolving("wORK").id.remote == "a1")
    }

    @Test func `a name shared by two calendars is ambiguous and lists their ids`() {
        #expect(throws: CalendarLookupError.ambiguous("HOME", matches: ["a2", "a3"])) {
            try calendars.resolving("HOME")
        }
    }

    @Test func `an unknown reference is not found`() {
        #expect(throws: CalendarLookupError.notFound("Garage")) { try calendars.resolving("Garage") }
    }

    @Test func `share targets parse as users, groups, domains or the public`() {
        #expect(AclScope("sam@example.com") == .user(EmailAddress("sam@example.com")!))
        #expect(AclScope("group:team@example.com") == .group(EmailAddress("team@example.com")!))
        #expect(AclScope("domain:Example.com") == .domain("example.com"))
        #expect(AclScope("example.com") == .domain("example.com"))
        #expect(AclScope("public") == .default)
        #expect(AclScope("not a target") == nil)
        #expect(AclScope("group:nobody") == nil)
    }
}
