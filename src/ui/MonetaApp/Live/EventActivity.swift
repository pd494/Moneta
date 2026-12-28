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

enum LiveDrawing {
    private static let key = "liveEventDrawn"
    private static var shared: UserDefaults? { UserDefaults(suiteName: WidgetSnapshot.group) }

    static func mark() { shared?.set(Date.now, forKey: key) }

    static func happened(since start: Date) -> Bool { (shared?.object(forKey: key) as? Date).map { $0 >= start } == true }
}
