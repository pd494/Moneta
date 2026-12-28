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
    private static let key = "liveEventsDrawn"
    private static let kept: TimeInterval = 4 * 86400
    private static var shared: UserDefaults? { UserDefaults(suiteName: WidgetSnapshot.group) }
    private static var drawn: [String: Date] { shared?.dictionary(forKey: key) as? [String: Date] ?? [:] }

    static func mark(_ event: LiveEvent) {
        var drawn = drawn
        guard drawn[event.id] == nil else { return }
        drawn[event.id] = .now
        shared?.set(drawn.filter { $0.value > .now - kept }, forKey: key)
    }

    static func happened(_ event: LiveEvent) -> Bool { drawn[event.id] != nil }
}
