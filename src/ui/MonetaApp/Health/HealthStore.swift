import HealthKit
import Moneta
import SwiftUI
import os

@MainActor let healthStore = HealthStore()

@MainActor @Observable final class HealthStore {
    private static let shownKey = "health"
    private static let log = Logger(subsystem: "app.moneta.ios", category: "health")
    private static let margin: TimeInterval = 45 * 86_400

    private(set) var shown = Set((UserDefaults.standard.stringArray(forKey: shownKey) ?? []).compactMap(HealthEntry.Kind.init(rawValue:)))
    private(set) var entries: [HealthEntry] = [] {
        didSet {
            groupByDay()
            save()
        }
    }
    private(set) var checked = false
    var opened: HealthEntry?
    private(set) var days: [Date: [HealthEntry]] = [:]
    @ObservationIgnored private var wanted = DateInterval(start: .now, duration: 0)
    @ObservationIgnored private var loaded: DateInterval?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var watching: [HealthEntry.Kind: HKObserverQuery] = [:]
    @ObservationIgnored private var asked: [HealthEntry.Kind: Task<Void, Never>] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?
    private let reader = HealthReader()

    init() {
        guard !shown.isEmpty, EventStore.fixture == nil, moneta.backend.launchedSignedIn, let saved: [HealthEntry] = firstFrame.read(.health) else { return }
        entries = saved.filter { shown.contains($0.kind) }
        days = Self.byDay(entries)
    }

    var available: Bool { EventStore.launchFixture != nil || HealthReader.available }

    func listed(on day: Date) -> [CalendarEvent] {
        entries(on: day).filter { $0.kind == .workouts || $0.ends(on: day) }.map(\.row)
    }

    func entries(on day: Date) -> [HealthEntry] { days[Calendar.current.startOfDay(for: day)] ?? [] }

    func open(_ row: CalendarEvent) { opened = entries.first { $0.id == row.id } }

    var settings: [String: String] { shown.isEmpty ? [:] : [Self.shownKey: encoded] }

    private var encoded: String { String(decoding: try! JSONEncoder().encode(HealthEntry.Kind.allCases.filter(shown.contains)), as: UTF8.self) }

    func show(_ kind: HealthEntry.Kind, _ on: Bool) {
        turn(kind, on)
        todoStore.saveSetting(Self.shownKey, encoded) { [self] in turn(kind, !on) }
    }

    func follow(_ settings: [String: String]) {
        guard available, let value = settings[Self.shownKey], let chosen = try? JSONDecoder().decode(Set<HealthEntry.Kind>.self, from: Data(value.utf8)) else { return }
        for kind in shown.symmetricDifference(chosen) { turn(kind, chosen.contains(kind)) }
    }

    private func turn(_ kind: HealthEntry.Kind, _ on: Bool) {
        if on { shown.insert(kind) } else { shown.remove(kind) }
        UserDefaults.standard.set(shown.map(\.rawValue), forKey: Self.shownKey)
        if on {
            checked = false
        } else {
            loading?.cancel()
            stopWatching(kind)
            entries.removeAll { $0.kind == kind }
        }
        refresh()
    }

    func look(at interval: DateInterval) {
        wanted = interval
        if let loaded, loaded.start <= interval.start, loaded.end >= interval.end { return }
        refresh()
    }

    func refresh() {
        guard !shown.isEmpty else { return }
        loading?.cancel()
        let shown = shown
        let interval = DateInterval(start: wanted.start - Self.margin, end: wanted.end + Self.margin)
        loaded = interval
        loading = Task {
            var found: [HealthEntry] = []
            for kind in shown {
                do {
                    found += try await read(kind, in: interval)
                } catch {
                    guard !Task.isCancelled else { return }
                    Self.log.error("Reading \(kind.rawValue) failed: \(error.localizedDescription)")
                    loaded = nil
                    found += entries.filter { $0.kind == kind }
                }
                guard !Task.isCancelled else { return }
            }
            checked = true
            if found != entries { entries = found }
        }
    }

    private func read(_ kind: HealthEntry.Kind, in interval: DateInterval) async throws -> [HealthEntry] {
        #if DEBUG
        if EventStore.launchFixture != nil { return HealthFixture.entries.filter { $0.kind == kind } }
        #endif
        await askOnce(for: kind)
        try Task.checkCancellation()
        watch(kind)
        switch kind {
        case .workouts: return try await reader.workouts(in: interval).map(HealthEntry.workout)
        case .sleep: return try await reader.sleep(in: interval).map(HealthEntry.sleep)
        }
    }

    private func askOnce(for kind: HealthEntry.Kind) async {
        let asking = asked[kind] ?? Task {
            do {
                try await reader.ask(for: kind)
            } catch {
                Self.log.error("Asking for \(kind.rawValue) failed: \(error.localizedDescription)")
                asked[kind] = nil
            }
        }
        asked[kind] = asking
        await asking.value
    }

    private func watch(_ kind: HealthEntry.Kind) {
        guard watching[kind] == nil else { return }
        watching[kind] = reader.watch(kind) { failed in
            Task { @MainActor in failed ? healthStore.stopWatching(kind) : healthStore.refresh() }
        }
    }

    private func stopWatching(_ kind: HealthEntry.Kind) {
        if let query = watching.removeValue(forKey: kind) { reader.stop(query) }
    }

    func groupByDay() {
        days = Self.byDay(entries)
    }

    private func save() {
        guard EventStore.fixture == nil else { return }
        saving?.cancel()
        saving = Task { await firstFrame.save(entries, as: .health) }
    }

    private static func byDay(_ entries: [HealthEntry]) -> [Date: [HealthEntry]] {
        let calendar = Calendar.current
        var days: [Date: [HealthEntry]] = [:]
        for entry in entries {
            var day = calendar.startOfDay(for: entry.start)
            repeat {
                days[day, default: []].append(entry)
                day = calendar.date(byAdding: .day, value: 1, to: day)!
            } while day < entry.end
        }
        return days
    }

    func clear() {
        loading?.cancel()
        watching.keys.forEach(stopWatching)
        UserDefaults.standard.removeObject(forKey: Self.shownKey)
        (shown, loaded, opened, checked, entries) = ([], nil, nil, false, [])
    }
}
