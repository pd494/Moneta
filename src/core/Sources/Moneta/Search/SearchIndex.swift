import Foundation

public struct SearchIndex: Sendable, Identifiable {
    private struct Entry {
        let occurrence: Occurrences.Occurrence
        let series: String
        let title: String
        let everything: [UInt8]
    }

    public let id = UUID()
    private let occurrences: Occurrences
    private let entries: [Entry]
    private let todos: [(todo: Todo, title: String, everything: [UInt8])]
    private let zone: TimeZone
    private let now: Date

    public init(events: [Event], todos: [Todo], zone: TimeZone, now: Date = .now) {
        self.zone = zone
        self.now = now
        occurrences = Occurrences(events, zone: zone)
        entries = occurrences.nearest(to: now).map { occurrence in
            let event = events[occurrence.item]
            let title = SearchQuery.fold(event.summary ?? "")
            let details = [event.location ?? "", event.notes] + event.guestNames
            return Entry(
                occurrence: occurrence, series: "\(event.calendar ?? "")\n\(event.recurringEventId ?? event.id)",
                title: title, everything: Array(([title] + details.map(SearchQuery.fold)).joined(separator: "\n").utf8))
        }
        self.todos = todos.map { todo in
            let title = SearchQuery.fold(todo.title)
            return (todo, title, Array((title + "\n" + SearchQuery.fold(todo.notes ?? "")).utf8))
        }
    }

    public func results(for query: SearchQuery) -> SearchResults? {
        guard !query.isEmpty else { return SearchResults(query: query, upcoming: [], todos: [], earlier: []) }
        var found: [String: Entry] = [:]
        for entry in entries {
            if Task.isCancelled { return nil }
            guard query.isFound(in: entry.everything) else { continue }
            if let other = found[entry.series], !isNearer(entry, than: other) { continue }
            found[entry.series] = entry
        }
        let matching = todos.filter { query.isFound(in: $0.everything) }
        return SearchResults(
            query: query,
            upcoming: days(of: found.values.filter(isUpcoming), query, ascending: true),
            todos: (matching.filter { query.starts($0.title) } + matching.filter { !query.starts($0.title) }).map(\.todo),
            earlier: days(of: found.values.filter { !isUpcoming($0) }, query, ascending: false))
    }

    private func isUpcoming(_ entry: Entry) -> Bool { entry.occurrence.end > now }

    private func isNearer(_ one: Entry, than other: Entry) -> Bool {
        guard isUpcoming(one) == isUpcoming(other) else { return isUpcoming(one) }
        return isUpcoming(one) == (one.occurrence.start < other.occurrence.start)
    }

    private func days(of entries: [Entry], _ query: SearchQuery, ascending: Bool) -> [SearchResults.Day] {
        let calendar = Calendar.gregorian(zone)
        let today = calendar.startOfDay(for: now)
        let days = Dictionary(grouping: entries) { entry in
            let day = calendar.startOfDay(for: entry.occurrence.start)
            return ascending ? max(day, today) : day
        }
        return days.sorted { ($0.key < $1.key) == ascending }.map { date, entries in
            let ranked = entries.map { (entry: $0, late: !query.starts($0.title)) }.sorted { one, other in
                if one.late != other.late { return other.late }
                return (one.entry.occurrence.start, one.entry.title, one.entry.series) < (other.entry.occurrence.start, other.entry.title, other.entry.series)
            }
            return SearchResults.Day(date: date, hits: ranked.map { hit($0.entry, query) })
        }
    }

    private func hit(_ entry: Entry, _ query: SearchQuery) -> SearchResults.Hit {
        let event = occurrences.event(entry.occurrence)
        return SearchResults.Hit(id: entry.series, event: event, detail: detail(of: event, title: entry.title, query))
    }

    private func detail(of event: Event, title: String, _ query: SearchQuery) -> String? {
        let missing = SearchQuery(query.words.filter { !title.contains($0) }.joined(separator: " "))
        if !missing.isEmpty {
            for text in [event.location ?? ""] + event.guestNames + [event.notes] {
                if let excerpt = missing.excerpt(of: text) { return excerpt }
            }
        }
        return event.location.flatMap { $0.isEmpty ? nil : $0 }
    }
}

public struct SearchResults: Sendable {
    public struct Hit: Sendable, Identifiable {
        public let id: String
        public let event: Event
        public let detail: String?
    }

    public struct Day: Sendable, Identifiable {
        public let date: Date
        public let hits: [Hit]

        public var id: Date { date }
    }

    public let query: SearchQuery
    public let upcoming: [Day]
    public let todos: [Todo]
    public let earlier: [Day]

    public var isEmpty: Bool { upcoming.isEmpty && todos.isEmpty && earlier.isEmpty }
}

extension Event {
    fileprivate var guestNames: [String] {
        (attendees ?? []).filter { $0.me != true }.flatMap { [$0.displayName, $0.email].compactMap(\.self) }
    }
}
