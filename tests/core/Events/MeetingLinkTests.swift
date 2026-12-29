import Foundation
import Testing
@testable import Moneta

@Test(arguments: [("", "https://a.example/jo"), ("Studio B", "Studio B, https://a.example/jo")])
func aMeetingLinkStandsAfterThePlace(place: String, both: String) {
    #expect(MeetingLink.add("https://a.example/jo", to: place) == both)
    #expect(MeetingLink.find(in: both)?.absoluteString == "https://a.example/jo")
    #expect(MeetingLink.remove(from: both) == place)
}

@Test(arguments: [
    (" zoom.us/j/1?pwd=x ", "https://zoom.us/j/1?pwd=x"), ("https://meet.acme.example/jo", "https://meet.acme.example/jo"),
    ("Studio B", nil), ("http://zoom.us/j/1", nil), ("zoom.us", nil), ("https://maps.app.goo.gl/abc", nil), ("", nil),
])
func aTypedMeetingLinkIsCompleted(typed: String, link: String?) { #expect(MeetingLink.read(typed) == link) }

@Test func onlyLinksOfCallServicesAreCompletedInAPlace() {
    #expect(MeetingLink.complete("whereby.com/jo") == "https://whereby.com/jo")
    #expect(MeetingLink.complete("Main St. 4/5") == "Main St. 4/5")
    #expect(MeetingLink.complete("a.example/jo") == "a.example/jo")
}

@Test func anEventWithItsOwnLinkGetsNoMeet() throws {
    var edit = EventEdit()
    edit.location = "https://a.example/jo"
    #expect(try edit.details(current: nil, autoMeet: true)["conferenceData"] == nil)
}

@Test(arguments: [("Coffee with Jo", "coffee-with-jo"), ("", ""), ("ab", nil), (String(repeating: "a", count: 41), nil)])
func theEndingOfABookingAddressIsReadable(typed: String, ending: String?) { #expect(BookingPage.ending(typed) == ending) }

@Test func aBookingAddressCanGoBackToARandomEnding() {
    var page = BookingPage(host: "Sam")
    #expect(page.ending == "")
    page.end(in: "coffee")
    #expect((page.secret, page.ending) == ("coffee", "coffee"))
    page.end(in: "")
    #expect(page.secret.count == 43)
}

@Test(arguments: [("Studio B", "Studio B, https://zoom.us/j/1"), ("", "https://zoom.us/j/1"), ("Cafe", "https://zoom.us/j/1, Cafe"), ("https://whereby.com/jo-", "https://whereby.com/jo-")])
func aNewPlaceKeepsTheLinkUnlessItBringsItsOwn(place: String, both: String) {
    #expect(MeetingLink.keep(from: "https://zoom.us/j/1, Cafe", in: place) == both)
}
