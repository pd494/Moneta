import Foundation
import MonetaDomain
import Testing

struct EventTargetTests {
    let id = EventID.generate()

    @Test(arguments: EditScope.allCases)
    func `a single event target carries no scope`(scope: EditScope) {
        let target = OccurrenceID.event(id).target(scope)
        #expect(target == .event(id))
        #expect(target.scope == nil)
    }

    @Test(arguments: EditScope.allCases)
    func `an instance target carries the chosen scope`(scope: EditScope) {
        let key = OccurrenceKey(series: id, originalStart: .instant(Date(timeIntervalSince1970: 1_797_000_000)))
        let target = OccurrenceID.instance(key).target(scope)
        #expect(target == .occurrence(key, scope))
        #expect(target.scope == scope)
    }
}
