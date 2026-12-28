import ActivityKit
import Moneta
import SwiftUI
import os

@MainActor let liveEvents = LiveEvents()

@MainActor @Observable final class LiveEvents {
    enum Status: Equatable {
        case none, next(LiveEvent, Date), ready(LiveEvent), showing(LiveEvent), closed(LiveEvent), undrawn, failed(String)
    }

    private static let log = Logger(subsystem: "app.moneta.ios", category: "live")
    private static let askedKey = "liveEventsAsked"
    private static let askedByKey = "liveEventsAskedBy"
    private static let drawingTime: TimeInterval = 5
    private static let sampleTime = Duration.seconds(25)
    private static let quiet = "Quiet.wav"
    private static let most = 4
    private static let reach: TimeInterval = 3 * 86400

    private(set) var allowed = ActivityAuthorizationInfo().areActivitiesEnabled
    @ObservationIgnored private var asked = UserDefaults.standard.dictionary(forKey: askedKey) as? [String: Date] ?? [:] {
        didSet { if asked != oldValue { UserDefaults.standard.set(asked, forKey: Self.askedKey) } }
    }
    private(set) var status = Status.none
    private(set) var sampling = false
    @ObservationIgnored private var sampled: Status?
    @ObservationIgnored private var left: Date?
    @ObservationIgnored private var away: DateInterval?
    @ObservationIgnored private var planning: Task<Void, Never>?

    init() {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        guard UserDefaults.standard.string(forKey: Self.askedByKey) != build else { return }
        UserDefaults.standard.set(build, forKey: Self.askedByKey)
        UserDefaults.standard.removeObject(forKey: Self.askedKey)
        asked = [:]
    }

    func moved(to phase: ScenePhase) {
        switch phase {
        case .background: left = .now
        case .active:
            if let left { away = Self.since(left) }
            left = nil
        default: break
        }
        plan()
    }

    func plan() {
        guard Self.demo != nil || !eventStore.loaded.calendars.isEmpty && EventStore.fixture == nil else { return }
        let last = planning
        last?.cancel()
        planning = Task {
            await last?.value
            guard !Task.isCancelled else { return }
            await update()
        }
    }

    func refresh() async {
        plan()
        await settle()
    }

    func settle() async {
        while let task = planning {
            await task.value
            if task == planning { return }
        }
    }

    func clear() {
        let last = planning
        last?.cancel()
        planning = Task {
            await last?.value
            for activity in Self.current { await Self.end(activity.id) }
            asked = [:]
        }
    }

    func showAgain() {
        sampled = nil
        if case .closed(let event) = status {
            asked[event.id] = nil
        } else {
            sample()
        }
        plan()
    }

    private func sample() {
        guard !sampling else { return }
        let now = Date.now
        let event = LiveEvent.sample(from: now + TimeInterval(preferences.saved.live.minutesBefore * 60))
        do {
            let id = try begin(event, preferences.saved.live)
            sampling = true
            let background = UIApplication.shared.beginBackgroundTask()
            Task {
                try? await Task.sleep(for: Self.sampleTime)
                await Self.end(id)
                sampling = false
                if missed(event, since: now) { settle(on: .undrawn) }
                UIApplication.shared.endBackgroundTask(background)
            }
        } catch {
            Self.log.error("Starting a sample failed: \(error.localizedDescription)")
            settle(on: .failed(error.localizedDescription))
        }
    }

    private func settle(on result: Status) {
        sampled = result
        status = result
    }

    func event(_ id: String) -> LiveEvent? {
        Self.current.first { $0.content.state.event.id == id }?.content.state.event
    }

    func join(_ id: String) {
        guard let call = event(id)?.call else { return }
        UIApplication.shared.open(call)
    }

    private static var current: [Activity<EventActivity>] {
        Activity<EventActivity>.activities.filter { [.active, .pending, .stale].contains($0.activityState) && !$0.content.state.event.isSample }
    }

    private func update() async {
        guard await eventStore.finishDrawing(), !Task.isCancelled else { return }
        allowed = ActivityAuthorizationInfo().areActivitiesEnabled
        guard allowed else { return asked = [:] }
        let choices = preferences.saved.live
        let now = Date.now
        let picked = choices.pick(Self.most, of: Self.demo ?? upcoming(from: now), at: now)
        for event in picked where asked[event.id] != nil { asked[event.id] = event.end }
        asked = asked.filter { $0.value > now }
        let canStart = UIApplication.shared.applicationState == .active
        for activity in Self.current {
            await follow(activity, picked, choices, canStart: canStart)
        }
        guard canStart, !Task.isCancelled else { return }
        if !sampling { for activity in Activity<EventActivity>.activities where activity.content.state.event.isSample { await Self.end(activity.id) } }
        let live = Set(Self.current.map(\.content.state.event.id))
        let front = choices.front(of: picked, at: now)
        var failure: Status?
        for event in picked where !live.contains(event.id) && (asked[event.id] == nil || choices.appears(event) > now || !LiveDrawing.happened(event)) {
            do {
                try start(event, choices)
                asked[event.id] = event.end
            } catch {
                Self.log.error("Starting a live event failed: \(error.localizedDescription)")
                if event == front { failure = .failed(error.localizedDescription) }
            }
        }
        status = sampled ?? failure ?? status(of: front, choices, at: now)
    }

    private func status(of event: LiveEvent?, _ choices: LiveChoices, at now: Date) -> Status {
        guard let event else { return .none }
        let appears = choices.appears(event)
        if appears > now { return .next(event, appears) }
        guard Self.current.contains(where: { $0.content.state.event.id == event.id }) else { return .closed(event) }
        if LiveDrawing.happened(event) { return .showing(event) }
        return missed(event, since: appears) ? .undrawn : .ready(event)
    }

    private func missed(_ event: LiveEvent, since start: Date) -> Bool {
        guard !LiveDrawing.happened(event), let away = left.map(Self.since) ?? away else { return false }
        return away.end.timeIntervalSince(max(away.start, start)) >= Self.drawingTime
    }

    private static func since(_ start: Date) -> DateInterval { DateInterval(start: start, end: max(start, .now)) }

    private func follow(_ activity: Activity<EventActivity>, _ picked: [LiveEvent], _ choices: LiveChoices, canStart: Bool) async {
        let shown = activity.content.state.event
        let pending = activity.activityState == .pending
        guard let event = picked.first(where: { $0.id == shown.id }) ?? (pending ? nil : shown.moved(in: picked.filter { asked[$0.id] == nil }, at: .now)) else {
            if shown.end > .now, choices.allows(shown), eventStore.loaded.awaits(shown.spot) { return }
            await Self.end(activity.id)
            asked[shown.id] = nil
            return
        }
        let next = state(event, choices)
        let appears = choices.appears(event)
        if pending || (canStart && appears > .now) {
            guard canStart, !pending || activity.content.state != next || activity.attributes.appears != appears else { return }
            await Self.end(activity.id)
            asked[shown.id] = nil
        } else if activity.content.state != next {
            await Self.update(activity.id, to: next)
            if event.id != shown.id { (asked[shown.id], asked[event.id]) = (nil, event.end) }
        }
    }

    private func begin(_ event: LiveEvent, _ choices: LiveChoices) throws -> String {
        try Activity.request(attributes: EventActivity(appears: choices.appears(event)), content: Self.content(state(event, choices)), pushType: nil).id
    }

    private func start(_ event: LiveEvent, _ choices: LiveChoices) throws {
        let appears = choices.appears(event)
        guard appears > .now else { return _ = try begin(event, choices) }
        let alert = AlertConfiguration(title: "\(event.title)", body: "\(event.hours)", sound: .named(Self.quiet))
        _ = try Activity.request(
            attributes: EventActivity(appears: appears), content: Self.content(state(event, choices)), pushType: nil, style: .standard, alertConfiguration: alert, start: appears)
    }

    private func state(_ event: LiveEvent, _ choices: LiveChoices) -> EventActivity.ContentState {
        EventActivity.ContentState(
            event: event, hours: event.hours, started: event.start <= max(.now, choices.appears(event)), showsTitle: choices.showsTitle, tapJoins: choices.tapJoins)
    }

    private nonisolated static func content(_ state: EventActivity.ContentState) -> ActivityContent<EventActivity.ContentState> {
        ActivityContent(state: state, staleDate: state.started ? state.event.end : state.event.start, relevanceScore: state.event.isSample ? .greatestFiniteMagnitude : state.event.priority)
    }

    @concurrent private static func end(_ id: String) async {
        for activity in Activity<EventActivity>.activities where activity.id == id { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    @concurrent private static func update(_ id: String, to state: EventActivity.ContentState) async {
        for activity in Activity<EventActivity>.activities where activity.id == id { await activity.update(content(state)) }
    }

    private func upcoming(from now: Date) -> [LiveEvent] {
        eventStore.rows(in: DateInterval(start: now, duration: Self.reach)).filter { !$0.declined && !$0.allDay }.compactMap { row in
            guard let event = eventStore.event(row) else { return nil }
            return LiveEvent(
                spot: EventSpot(event: row.id, calendar: row.calendar, account: event.account, start: row.start),
                title: row.label, end: row.end, color: event.color ?? EventForm.hex(event.colorId), place: event.placeName, call: event.callLink, isTodo: event.todo != nil)
        }
    }
}

extension LiveEvent {
    private static let sampleID = "sample"

    static func sample(from start: Date) -> LiveEvent {
        LiveEvent(
            spot: EventSpot(event: sampleID, calendar: "", account: nil, start: start), title: "Coffee with Maya", end: start + 1800,
            color: "#6F63D9", call: URL(string: "https://meet.google.com"))
    }

    var isSample: Bool { spot.calendar.isEmpty && spot.event == Self.sampleID }
}

#if DEBUG
extension LiveEvents {
    private static let launched = Date.now

    fileprivate static let demo: [LiveEvent]? = switch UserDefaults.standard.string(forKey: "liveDemo") {
    case "soon": [sample("Design review", in: 9.7, for: 45, place: "Studio B", call: true)]
    case "now": [sample("Design review", in: -12, for: 45, call: true)]
    case "scheduled": [sample("Design review", in: 15.4, for: 45, call: true)]
    case "starting": [sample("Design review", in: 1, for: 45, call: true)]
    case "plain": [sample("Lunch with Maya", in: 5, for: 60, color: "#E8AA25", place: "Tartine")]
    case "todo": [sample("Book flights", in: -5, for: 30, color: "#42B780", todo: true)]
    case "ending": [sample("Design review", in: -20, for: 20.6, call: true)]
    case "wordy": [sample("Quarterly business review with Northwind Industries Holdings leadership team (Q4 FY26)", in: -70, for: 600, color: "#E8AA25",
                          place: "Benachrichtigungseinstellungen Conference Center", call: true)]
    default: nil
    }

    private static func sample(_ title: String, in minutes: Double, for length: Double, color: String = "#6F63D9", place: String? = nil, call: Bool = false, todo: Bool = false) -> LiveEvent {
        let start = launched + minutes * 60
        return LiveEvent(
            spot: EventSpot(event: "demo", calendar: "fixture", account: nil, start: start), title: title, end: start + length * 60,
            color: color, place: place, call: call ? URL(string: "https://meet.google.com/abc-defg-hij") : nil, isTodo: todo)
    }
}
#else
extension LiveEvents {
    fileprivate static let demo: [LiveEvent]? = nil
}
#endif
