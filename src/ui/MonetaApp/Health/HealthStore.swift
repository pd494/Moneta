import HealthKit
import Moneta
import SwiftUI
import os

@MainActor let healthStore = HealthStore()

@MainActor @Observable final class HealthStore {
    private static let shownKey = "health"
    private static let log = Logger(subsystem: "app.moneta.ios", category: "health")
    private static let margin: TimeInterval = 45 * 86_400

    private(set) var shown = Set(HealthEntry.Kind.allCases.filter { (UserDefaults.standard.stringArray(forKey: shownKey) ?? []).contains($0.rawValue) })
    private(set) var entries: [HealthEntry] = []
    private(set) var checked = false
    var opened: HealthEntry?
    private var days: [Date: [HealthEntry]] = [:]
    @ObservationIgnored private var wanted = DateInterval(start: .now, duration: 0)
    @ObservationIgnored private var loaded: DateInterval?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var watching: [HealthEntry.Kind: HKObserverQuery] = [:]
    private let reader = HealthReader()

    var available: Bool { EventStore.fixture != nil || HealthReader.available }

    func workouts(on day: Date) -> [CalendarEvent] { entries(on: day).filter { $0.kind == .workouts }.map(\.row) }

    func sleep(on day: Date) -> [HealthEntry] { entries(on: day).filter { $0.kind == .sleep } }

    func listed(on day: Date) -> [CalendarEvent] {
        entries(on: day).filter { $0.kind == .workouts || Calendar.current.isDate($0.end, inSameDayAs: day) }.map(\.row)
    }

    private func entries(on day: Date) -> [HealthEntry] { days[Calendar.current.startOfDay(for: day)] ?? [] }

    func open(_ row: CalendarEvent) { opened = entries.first { $0.id == row.id } }

    func show(_ kind: HealthEntry.Kind, _ on: Bool) async {
        if on { shown.insert(kind) } else { shown.remove(kind) }
        UserDefaults.standard.set(shown.map(\.rawValue), forKey: Self.shownKey)
        guard on else {
            loading?.cancel()
            keep(entries.filter { $0.kind != kind })
            return refresh()
        }
        checked = false
        if EventStore.fixture == nil {
            do {
                try await reader.ask(for: kind)
            } catch {
                Self.log.error("Asking for Apple Health failed: \(error.localizedDescription)")
            }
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
        watch()
        loading?.cancel()
        let shown = shown
        let interval = DateInterval(start: wanted.start - Self.margin, end: wanted.end + Self.margin)
        loaded = interval
        loading = Task {
            do {
                let found = try await read(shown, in: interval)
                guard !Task.isCancelled else { return }
                checked = true
                if found != entries { keep(found) }
            } catch is CancellationError {
            } catch {
                Self.log.error("Reading Apple Health failed: \(error.localizedDescription)")
                if !Task.isCancelled { loaded = nil }
            }
        }
    }

    private func read(_ kinds: Set<HealthEntry.Kind>, in interval: DateInterval) async throws -> [HealthEntry] {
        #if DEBUG
        if EventStore.fixture != nil { return HealthFixture.entries.filter { kinds.contains($0.kind) } }
        #endif
        let workouts = try await kinds.contains(.workouts) ? reader.workouts(in: interval) : []
        let sleep = try await kinds.contains(.sleep) ? reader.sleep(in: interval) : []
        return workouts.map(HealthEntry.workout) + sleep.map(HealthEntry.sleep)
    }

    private func watch() {
        guard EventStore.fixture == nil else { return }
        for kind in shown where watching[kind] == nil {
            watching[kind] = reader.watch(kind) { Task { @MainActor in healthStore.refresh() } }
        }
    }

    private func keep(_ entries: [HealthEntry]) {
        self.entries = entries
        arrange()
    }

    func arrange() {
        let calendar = Calendar.current
        var days: [Date: [HealthEntry]] = [:]
        for entry in entries {
            var day = calendar.startOfDay(for: entry.start)
            repeat {
                days[day, default: []].append(entry)
                day = calendar.date(byAdding: .day, value: 1, to: day)!
            } while day < entry.end
        }
        self.days = days
        eventStore.redrawAll()
    }

    func clear() {
        loading?.cancel()
        watching.values.forEach(reader.stop)
        UserDefaults.standard.removeObject(forKey: Self.shownKey)
        (shown, watching, loaded, opened, checked) = ([], [:], nil, nil, false)
        keep([])
    }
}
