import Foundation

public struct SearchIndex: Sendable, Identifiable {
    private struct Entry {
        let occurrence: Occurrences.Occurrence
        let series: String
        let text: SearchText
    }

    private struct Found {
        var events: [String: Entry] = [:]
        var todos: [(todo: Todo, text: SearchText)] = []

        var isEmpty: Bool { events.isEmpty && todos.isEmpty }
    }

    private static let mostSimilar = 20

    public let id = UUID()
    private let occurrences: Occurrences
    private let entries: [Entry]
    private let todos: [(todo: Todo, text: SearchText)]
    private let vocabulary: Set<String>
    private let forms: [String: [String]]
    private let meanings: Meanings
    private let zone: TimeZone
    private let now: Date

    public init(events: [Event], todos: [Todo], zone: TimeZone, now: Date = .now) {
        self.init(events: events, todos: todos, zone: zone, now: now, meanings: .english)
    }

    init(events: [Event], todos: [Todo], zone: TimeZone, now: Date, meanings: Meanings) {
        self.zone = zone
        self.now = now
        self.meanings = meanings
        occurrences = Occurrences(events, zone: zone)
        entries = occurrences.nearest(to: now).map { occurrence in
            let event = events[occurrence.item]
            let place = event.location.flatMap { $0.contains("://") ? nil : $0 } ?? ""
            return Entry(
                occurrence: occurrence, series: "\(event.calendar ?? "")\n\(event.recurringEventId ?? event.id)",
                text: SearchText(
                    title: event.summary ?? "", names: [place] + event.guests.map { $0.displayName ?? String($0.email.prefix { $0 != "@" }) },
                    details: [event.location ?? "", event.notes] + event.guestNames))
        }
        self.todos = todos.map { ($0, SearchText(title: $0.title, details: [$0.notes ?? ""])) }
        vocabulary = Set((entries.map(\.text) + self.todos.map(\.text)).flatMap(\.words))
        forms = Dictionary(grouping: vocabulary, by: Meanings.singular)
    }

    public func results(for typed: SearchQuery) -> SearchResults? {
        guard !typed.isEmpty else { return SearchResults(query: typed) }
        var query = corrected(typed, knownWords: false)
        guard var exact = found(query) else { return nil }
        for index in query.words.indices { query.words[index].similar = known(Meanings.similar(to: query.words[index].text)) }
        guard var similar = found(query, besides: exact) else { return nil }
        if exact.isEmpty, similar.isEmpty {
            query = corrected(query, knownWords: true)
            guard let respelled = found(query) else { return nil }
            exact = respelled
        }
        if exact.isEmpty, similar.isEmpty {
            for index in query.words.indices {
                let word = query.words[index].text
                query.words[index].similar.formUnion(known(Meanings.similar(to: word, unfinished: true).union(meanings.near(word))))
            }
            guard let near = found(query) else { return nil }
            similar = near
            if near.isEmpty {
                query = query.withoutFillers
                guard let closest = closest(to: query) else { return nil }
                similar = closest
            }
        }
        return SearchResults(query: query, exact: matches(exact, query), similar: matches(nearest(similar), query))
    }

    private func known(_ words: some Sequence<String>) -> Set<String> {
        Set(Set(words.map(Meanings.singular)).flatMap { forms[$0] ?? [] })
    }

    private func corrected(_ query: SearchQuery, knownWords: Bool) -> SearchQuery {
        var query = query
        for index in query.words.indices {
            let typed = query.words[index].text
            if isSpelledRight(typed) {
                guard typed.count > 4, meanings.knows(typed) else { continue }
                query.words[index].misspelled = vocabulary.filter { $0 != typed && Spelling.edits(from: typed, to: $0) != nil && !meanings.knows($0) }
            } else if knownWords || !meanings.knows(typed) {
                let edits = Dictionary(uniqueKeysWithValues: vocabulary.compactMap { word in
                    Spelling.edits(from: typed, to: word, unfinished: typed.count > 4).map { (word, $0) }
                })
                let fewest = edits.values.min()
                query.words[index].misspelled = Set(edits.filter { $0.value == fewest }.keys)
            }
        }
        return query
    }

    private func isSpelledRight(_ typed: String) -> Bool {
        let texts = [entries.map(\.text), todos.map(\.text)].joined()
        return texts.contains { $0.hasWord(startingWith: typed) } || meanings.knows(typed) && texts.contains { $0.contains(typed) }
    }

    private func found(_ query: SearchQuery, besides other: Found = Found()) -> Found? {
        let words = query.words.map(SearchText.Matcher.init)
        return found(besides: other) { text in words.allSatisfy { $0.matches(text) } }
    }

    private func closest(to query: SearchQuery) -> Found? {
        guard query.words.count > 1 else { return Found() }
        let words = query.words.map(SearchText.Matcher.init)
        func score(_ text: SearchText) -> Int { words.count { $0.matches(text) } }
        let best = (entries.map(\.text) + todos.map(\.text)).map(score).max() ?? 0
        guard best * 2 >= words.count else { return Found() }
        return found { score($0) == best }
    }

    private func found(besides other: Found = Found(), where matches: (SearchText) -> Bool) -> Found? {
        let known = Set(other.todos.map(\.todo.id))
        var found = Found()
        for entry in entries {
            if Task.isCancelled { return nil }
            guard other.events[entry.series] == nil, matches(entry.text) else { continue }
            if let kept = found.events[entry.series], !isNearer(entry, than: kept) { continue }
            found.events[entry.series] = entry
        }
        found.todos = todos.filter { !known.contains($0.todo.id) && matches($0.text) }
        return found
    }

    private func nearest(_ found: Found) -> Found {
        func distance(_ entry: Entry) -> TimeInterval { abs(entry.occurrence.start.timeIntervalSince(now)) }
        let events = found.events.sorted { distance($0.value) < distance($1.value) }.prefix(Self.mostSimilar)
        return Found(events: Dictionary(uniqueKeysWithValues: Array(events)), todos: Array(found.todos.prefix(Self.mostSimilar)))
    }

    private func matches(_ found: Found, _ query: SearchQuery) -> SearchResults.Matches {
        SearchResults.Matches(
            upcoming: days(of: found.events.values.filter(isUpcoming), query, ascending: true),
            todos: (found.todos.filter { query.starts($0.text.title) } + found.todos.filter { !query.starts($0.text.title) }).map(\.todo),
            earlier: days(of: found.events.values.filter { !isUpcoming($0) }, query, ascending: false))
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
            let ranked = entries.map { (entry: $0, late: !query.starts($0.text.title)) }.sorted { one, other in
                if one.late != other.late { return other.late }
                return (one.entry.occurrence.start, one.entry.text.title, one.entry.series) < (other.entry.occurrence.start, other.entry.text.title, other.entry.series)
            }
            return SearchResults.Day(date: date, hits: ranked.map { hit($0.entry, query) })
        }
    }

    private func hit(_ entry: Entry, _ query: SearchQuery) -> SearchResults.Hit {
        let event = occurrences.event(entry.occurrence)
        return SearchResults.Hit(id: entry.series, event: event, detail: detail(of: event, title: entry.text.title, query))
    }

    private func detail(of event: Event, title: String, _ query: SearchQuery) -> String? {
        query.excerpt(of: [event.location ?? ""] + event.guestNames + [event.notes], missingFrom: title)
            ?? event.location.flatMap { $0.isEmpty ? nil : $0 }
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

    public struct Matches: Sendable {
        public var upcoming: [Day] = []
        public var todos: [Todo] = []
        public var earlier: [Day] = []

        public var isEmpty: Bool { upcoming.isEmpty && todos.isEmpty && earlier.isEmpty }
    }

    public let query: SearchQuery
    public var exact = Matches()
    public var similar = Matches()

    public var isEmpty: Bool { exact.isEmpty && similar.isEmpty }
}

extension Event {
    fileprivate var guests: [Attendee] { (attendees ?? []).filter { $0.me != true } }

    fileprivate var guestNames: [String] {
        guests.flatMap { [$0.displayName, $0.email].compactMap(\.self) }
    }
}
