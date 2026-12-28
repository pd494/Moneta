import Foundation
import Testing

@testable import Moneta

@Test(arguments: [
    ("Pacific Standard Time", "America/Los_Angeles"), ("W. Europe Standard Time", "Europe/Berlin"), ("India Standard Time", "Asia/Kolkata"),
    ("Tokyo Standard Time", "Asia/Tokyo"), ("UTC", "UTC"),
])
func outlookZoneNamesRoundTrip(name: String, identifier: String) throws {
    let zone = try #require(OutlookZone.zone(named: name))
    #expect(zone.secondsFromGMT(for: at("2027-07-01", .gmt)) == TimeZone(identifier: identifier)?.secondsFromGMT(for: at("2027-07-01", .gmt)))
    #expect(OutlookZone.name(of: try #require(TimeZone(identifier: identifier))) == name)
}

@Test(arguments: [("America/Detroit", "Eastern Standard Time"), ("GMT", "UTC"), ("Asia/Ho_Chi_Minh", "SE Asia Standard Time")])
func aZoneOutlookDoesNotNameTakesOneWithTheSameClock(identifier: String, name: String) throws {
    #expect(OutlookZone.name(of: try #require(TimeZone(identifier: identifier))) == name)
}

@Test func outlookZonesAreReadByIANANameAndUnknownOnesAreNot() {
    #expect(OutlookZone.zone(named: "Europe/Madrid")?.identifier == "Europe/Madrid")
    #expect(OutlookZone.zone(named: "tzone://Microsoft/Custom") == nil)
    #expect(OutlookZone.zone(named: nil) == nil)
}
