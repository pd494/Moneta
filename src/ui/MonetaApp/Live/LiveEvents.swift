import ActivityKit
import Moneta
import SwiftUI
import os

@MainActor let liveEvents = LiveEvents()

@MainActor @Observable final class LiveEvents {
    enum Status: Equatable {
        case none, next(LiveEvent, Date), ready(LiveEvent), showing(LiveEvent), closed(LiveEvent), undrawn, failed(String)
    }

    private struct Ending: Equatable {
        let token: Data
        let end: Date
    }

    private static let log = Logger(subsystem: "app.moneta.ios", category: "live")
    private static let askedKey = "liveEventsAsked"
    private static let closedKey = "liveEventsClosed"
    private static let drawingTime: TimeInterval = 5
    private static let sampleTime = Duration.seconds(25)
    private static let doneTime = Duration.milliseconds(900)
    private static let sendingTime = Duration.seconds(8)
    private static let quiet = "Quiet.wav"
    private static let most = 4
    private static let reach: TimeInterval = 3 * 86400

    private(set) var allowed = ActivityAuthorizationInfo().areActivitiesEnabled
    @ObservationIgnored private var asked = UserDefaults.standard.dictionary(forKey: askedKey) as? [String: Date] ?? [:] {
        didSet { if asked != oldValue { UserDefaults.standard.set(asked, forKey: Self.askedKey) } }
    }
    @ObservationIgnored private var closed = UserDefaults.standard.dictionary(forKey: closedKey) as? [String: Date] ?? [:] {
        didSet { if closed != oldValue { UserDefaults.standard.set(closed, forKey: Self.closedKey) } }
    }
    private(set) var status = Status.none
    private(set) var sampling = false
    @ObservationIgnored private var finishing: Set<String> = []
    @ObservationIgnored private var listening: Set<String> = []
    @ObservationIgnored private var sent: [String: Ending] = [:]
    @ObservationIgnored private var sampled: Status?
    @ObservationIgnored private var left: Date?
    @ObservationIgnored private var away: DateInterval?
    @ObservationIgnored private var planning: Task<Void, Never>?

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
            closed = [:]
        }
    }

    func showAgain() {
        sampled = nil
        if case .closed(let event) = status {
            asked[event.id] = nil
            closed[event.id] = nil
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

    func hide() async {
        let shown = Activity<EventActivity>.activities.filter { $0.activityState != .pending }
        for event in shown.map(\.content.state.event) { closed[event.id] = event.end }
        for activity in shown { await Self.end(activity.id) }
        plan()
    }

    func finish(_ todo: String, of id: String) async {
        guard finishing.insert(id).inserted else { return }
        let shown = Self.current.first { $0.content.state.event.id == id }.map { ($0.id, $0.content.state) }
        if let (activity, state) = shown { await Self.show(state, done: true, on: activity) }
        async let pause: Void? = try? Task.sleep(for: Self.doneTime)
        let saved = await todoStore.finish(todo)
        _ = await pause
        if let (activity, state) = shown {
            if saved {
                asked[id] = state.event.end
                await Self.end(activity)
            } else {
                await Self.show(state, done: nil, on: activity)
            }
        }
        finishing.remove(id)
        if saved { widgetFeed.finish(todo) }
        plan()
        await todoStore.finishSending(within: Self.sendingTime)
    }

    private static func show(_ state: EventActivity.ContentState, done: Bool?, on activity: String) async {
        var state = state
        state.done = done
        await update(activity, to: state)
    }

    var nextChange: Date? {
        Self.current.map(\.content.state.event).flatMap { [$0.start, $0.end] }.filter { $0 > .now }.min()
    }

    func join(_ id: String) {
        guard let call = event(id)?.call else { return }
        UIApplication.shared.open(call)
    }

    private static var current: [Activity<EventActivity>] {
        Activity<EventActivity>.activities.filter { [.active, .pending, .stale].contains($0.activityState) && !$0.content.state.event.isSample }
    }

    private func update() async {
        guard await eventStore.finishDrawing(), todoStore.status != .loading, !Task.isCancelled else { return }
        allowed = ActivityAuthorizationInfo().areActivitiesEnabled
        guard allowed else { return asked = [:] }
        defer { listen() }
        let choices = preferences.saved.live
        let now = Date.now
        let picked = choices.pick(Self.most, of: Self.demo ?? upcoming(from: now), at: now)
        for event in picked where asked[event.id] != nil { asked[event.id] = event.end }
        asked = asked.filter { $0.value > now }
        closed = closed.filter { $0.value > now }
        let canStart = UIApplication.shared.applicationState == .active
        for activity in Self.current {
            await follow(activity, picked, choices, canStart: canStart)
        }
        guard canStart, !Task.isCancelled else { return }
        if !sampling { for activity in Activity<EventActivity>.activities where activity.content.state.event.isSample { await Self.end(activity.id) } }
        let live = Set(Self.current.map(\.content.state.event.id))
        let front = choices.front(of: picked, at: now)
        var failure: Status?
        for event in picked where !live.contains(event.id) && isWaiting(event, choices, at: now) {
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

    private func isWaiting(_ event: LiveEvent, _ choices: LiveChoices, at now: Date) -> Bool {
        if finishing.contains(event.id) || closed[event.id] != nil { return false }
        return asked[event.id] == nil || choices.appears(event) > now || !LiveDrawing.happened(event)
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
        guard !finishing.contains(shown.id) else { return }
        let pending = activity.activityState == .pending
        guard let event = picked.first(where: { $0.id == shown.id }) ?? (pending ? nil : shown.moved(in: picked.filter { asked[$0.id] == nil }, at: .now)) else {
            if shown.end > .now, choices.allows(shown), eventStore.loaded.awaits(shown.spot) { return }
            await Self.end(activity.id)
            asked[shown.id] = nil
            return
        }
        let next = state(event, choices)
        let appears = choices.appears(event)
        let changed = activity.content.state != next || abs((activity.content.staleDate ?? .distantPast).timeIntervalSince(event.end)) > 1
        if pending || (canStart && appears > .now) {
            guard canStart, !pending || changed || activity.attributes.appears != appears else { return }
            await Self.end(activity.id)
            asked[shown.id] = nil
        } else if changed {
            await Self.update(activity.id, to: next)
            if event.id != shown.id { (asked[shown.id], asked[event.id]) = (nil, event.end) }
        }
    }

    private func begin(_ event: LiveEvent, _ choices: LiveChoices) throws -> String {
        let (attributes, content) = (EventActivity(appears: choices.appears(event)), Self.content(state(event, choices)))
        return try Self.withPushes { try Activity.request(attributes: attributes, content: content, pushType: $0).id }
    }

    private func start(_ event: LiveEvent, _ choices: LiveChoices) throws {
        let appears = choices.appears(event)
        guard appears > .now else { return _ = try begin(event, choices) }
        let alert = AlertConfiguration(title: "\(event.title)", body: "\(event.hours)", sound: .named(Self.quiet))
        let content = Self.content(state(event, choices))
        _ = try Self.withPushes {
            try Activity.request(attributes: EventActivity(appears: appears), content: content, pushType: $0, style: .standard, alertConfiguration: alert, start: appears).id
        }
    }

    private static func withPushes(_ request: (PushType?) throws -> String) throws -> String {
        if EventStore.fixture == nil, let id = try? request(.token) { return id }
        return try request(nil)
    }

    func listen() {
        guard EventStore.fixture == nil else { return }
        for activity in Self.current {
            let id = activity.id
            if let token = activity.pushToken { endOnTime(id, token) }
            guard listening.insert(id).inserted else { continue }
            Task {
                for await token in activity.pushTokenUpdates { endOnTime(id, token) }
                listening.remove(id)
                sent[id] = nil
            }
        }
    }

    private func endOnTime(_ id: String, _ token: Data) {
        guard let end = Self.current.first(where: { $0.id == id })?.content.state.event.end, let bundleID = Bundle.main.bundleIdentifier else { return }
        let ending = Ending(token: token, end: end)
        guard sent[id] != ending else { return }
        sent[id] = ending
        Task {
            do {
                try await moneta.backend.endLiveActivity(id, at: end, token: token, sandbox: Pushes.sandbox, bundleID: bundleID)
            } catch {
                Self.log.error("Asking for a push at the end failed: \(error.localizedDescription)")
                if sent[id] == ending { sent[id] = nil }
            }
        }
    }

    private func state(_ event: LiveEvent, _ choices: LiveChoices) -> EventActivity.ContentState {
        EventActivity.ContentState(
            event: event, hours: event.hours, started: event.start <= max(.now, choices.appears(event)), showsTitle: choices.showsTitle, tapJoins: choices.tapJoins)
    }

    private nonisolated static func content(_ state: EventActivity.ContentState) -> ActivityContent<EventActivity.ContentState> {
        ActivityContent(state: state, staleDate: state.event.end, relevanceScore: state.event.isSample ? .greatestFiniteMagnitude : state.event.priority)
    }

    @concurrent private static func end(_ id: String) async {
        for activity in Activity<EventActivity>.activities where activity.id == id { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    @concurrent private static func update(_ id: String, to state: EventActivity.ContentState) async {
        for activity in Activity<EventActivity>.activities where activity.id == id { await activity.update(content(state)) }
    }

    private func upcoming(from now: Date) -> [LiveEvent] {
        let done = Set(todoStore.todos.filter(todoStore.isDone).map(\.id))
        let checkable = Set(todoStore.todos.filter { $0.repeat == nil }.map(\.id))
        return eventStore.rows(in: DateInterval(start: now, duration: Self.reach)).filter { !$0.declined && !$0.allDay }.compactMap { row in
            guard let event = eventStore.event(row), event.todo.map(done.contains) != true else { return nil }
            return LiveEvent(
                spot: EventSpot(event: row.id, calendar: row.calendar, account: event.account, start: row.start),
                title: row.label, end: row.end, color: event.color ?? EventForm.hex(event.colorId), place: event.placeName, call: event.callLink, todo: event.todo.flatMap { checkable.contains($0) ? $0 : nil })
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
    case "todo": [sample("Book flights", in: -5, for: 30, color: "#42B780", todo: "review")]
    case "ending": [sample("Design review", in: -20, for: 20.6, call: true)]
    case "wordy": [sample("Quarterly business review with Northwind Industries Holdings leadership team (Q4 FY26)", in: -70, for: 600, color: "#E8AA25",
                          place: "Benachrichtigungseinstellungen Conference Center", call: true)]
    default: nil
    }

    private static func sample(_ title: String, in minutes: Double, for length: Double, color: String = "#6F63D9", place: String? = nil, call: Bool = false, todo: String? = nil) -> LiveEvent {
        let start = launched + minutes * 60
        return LiveEvent(
            spot: EventSpot(event: "demo", calendar: "fixture", account: nil, start: start), title: title, end: start + length * 60,
            color: color, place: place, call: call ? URL(string: "https://meet.google.com/abc-defg-hij") : nil, todo: todo)
    }
}
#else
extension LiveEvents {
    fileprivate static let demo: [LiveEvent]? = nil
}
#endif
