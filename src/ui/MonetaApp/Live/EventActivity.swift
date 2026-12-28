import ActivityKit
import Foundation
import Moneta

struct EventActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let event: LiveEvent
        let hours: String
        let started: Bool
        let showsTitle: Bool
        let tapJoins: Bool
    }

    let appears: Date
}

extension EventActivity.ContentState {
    var detail: String { [hours, event.place].compactMap(\.self).joined(separator: " · ") }

    var link: WidgetLink { tapJoins && event.call != nil ? .join(event.id) : .event(event.id) }

    func isOver(stale: Bool) -> Bool { stale && started }
}
