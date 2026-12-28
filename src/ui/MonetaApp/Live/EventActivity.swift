import ActivityKit
import Foundation
import Moneta

struct EventActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let event: LiveEvent
        let started: Bool
        let showsTitle: Bool
        let tapJoins: Bool
    }

    let id: String
    let appears: Date
}

extension EventActivity.ContentState {
    var link: WidgetLink { tapJoins && event.call != nil ? .join(event.id) : .event(event.id) }
}
