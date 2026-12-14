import Foundation
import Testing

@testable import Moneta

@Test func aBlockIsDoneWhenItCarriesTheSharedDoneMark() throws {
    let start = timed("2036-05-06 10:00")
    let open = try decode(Event.self, #"{"id":"x","start":\#(start),"end":\#(start),"extendedProperties":{"shared":{"monetaTodo":"t1"}}}"#)
    let done = try decode(
        Event.self,
        #"{"id":"x","start":\#(start),"end":\#(start),"extendedProperties":{"shared":{"monetaTodo":"t1","monetaDone":"true"}}}"#)
    let hidden = try decode(
        Event.self, #"{"id":"x","start":\#(start),"end":\#(start),"extendedProperties":{"private":{"monetaDone":"true"}}}"#)
    let plain = try event(start, start)
    #expect(!open.done)
    #expect(done.done)
    #expect(!hidden.done)
    #expect(!plain.done)
    #expect(open.extendedProperties?["shared"]?["monetaTodo"] == "t1")
}
