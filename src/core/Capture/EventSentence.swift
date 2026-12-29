import Foundation

public struct EventSentence: Equatable, Sendable {
    public struct Times: Equatable, Sendable {
        public let start: Date
        public let end: Date
        public let allDay: Bool

        public init(start: Date, end: Date, allDay: Bool) {
            self.start = start
            self.end = end
            self.allDay = allDay
        }
    }

    public let text: String
    public let title: String
    public let times: Times?
    public let rule: String?
    public let place: String?
    public let people: [Contact]
    public let phrases: [Range<String.Index>]

    public var hasDetails: Bool { times != nil || rule != nil || place != nil }

    public var used: EventSentence {
        EventSentence(text: title, title: title, times: nil, rule: nil, place: nil, people: people, phrases: [])
    }
}

public struct EventSentenceReader: Sendable {
    private static let morning = 9
    private static let defaultMinutes = 60
    private static let longestName = 3

    private let people: [Contact]
    private let places: [String: String]
    private let findDate: Due.Finder
    private let findNames: @Sendable (String) -> [String]

    public init(_ loaded: LoadedCalendars, contacts: [Contact]) {
        self.init(loaded, contacts: contacts, findDate: Due.detected, findNames: SentenceCapture.personNames)
    }

    init(_ loaded: LoadedCalendars, contacts: [Contact], findDate: @escaping Due.Finder, findNames: @escaping @Sendable (String) -> [String]) {
        let mine = Set(loaded.calendars.map { $0.id.lowercased() })
        var places: [String: String] = [:]
        var people: Set<Contact> = []
        for event in loaded.events {
            if let location = event.location, let name = event.placeName { places[SearchQuery.fold(name)] = location }
            for guest in event.attendees ?? [] where guest.me != true && guest.resource != true && guest.displayName != nil {
                let email = guest.email.lowercased()
                if !mine.contains(email) { people.insert(Contact(person: email, name: guest.displayName, email: email, photo: nil)) }
            }
        }
        self.people = contacts + people
        self.places = places
        self.findDate = findDate
        self.findNames = findNames
    }

    public func read(_ text: String, plain: [String] = [], card: EventSentence.Times, in zone: TimeZone, now: Date = .now) async -> EventSentence? {
        var phrases = Phrases(in: text, plain: plain)
        var title = phrases.readable
        let timing = await Timing(takenFrom: &title, in: zone, now: now, find: findDate)
        if timing.isEmpty { title = phrases.readable }
        phrases.take(leaving: title)
        let place = takePlace(from: &title)
        phrases.take(leaving: title)
        title = phrases.restored(title)
        if timing.marksDay, title.contains(/\bbirthday$/.ignoresCase()) {
            let day = calendarDay(of: timing, in: zone)
            return EventSentence(text: text, title: title, times: day, rule: "RRULE:FREQ=YEARLY", place: place, people: [], phrases: phrases.ranges)
        }
        let sentence = EventSentence(
            text: text, title: title, times: timing.isEmpty ? nil : times(timing, card: card, in: zone, now: now),
            rule: timing.repeating.map { "RRULE:" + $0.rule }, place: place, people: guests(in: title), phrases: phrases.ranges)
        return sentence.hasDetails || !sentence.people.isEmpty ? sentence : nil
    }

    private func calendarDay(of timing: Timing, in zone: TimeZone) -> EventSentence.Times? {
        guard case .day(let day) = timing.due, let start = Calendar.gregorian(zone).date(from: day) else { return nil }
        return EventSentence.Times(start: start, end: Calendar.gregorian(zone).adding(days: 1, to: start), allDay: true)
    }

    private func times(_ timing: Timing, card: EventSentence.Times, in zone: TimeZone, now: Date) -> EventSentence.Times {
        let calendar = Calendar.gregorian(zone)
        func moved(_ time: Date, to day: Date) -> Date {
            let clock = calendar.dateComponents([.hour, .minute], from: time)
            return calendar.date(bySettingHour: clock.hour!, minute: clock.minute!, second: 0, of: day)!
        }
        let days = timing.minutes.flatMap { $0 >= minutesPerDay ? $0 / minutesPerDay : nil }
        var start = card.start
        var allDay = card.allDay
        switch timing.due {
        case .day(let day):
            start = moved(card.start, to: calendar.date(from: day)!)
            if days != nil { allDay = true }
        case .at(let time):
            start = timing.namesDay || calendar.isDate(card.start, inSameDayAs: now) ? time : moved(time, to: card.start)
            allDay = false
        case nil: break
        }
        if allDay, timing.minutes != nil, days == nil {
            start = calendar.date(bySettingHour: Self.morning, minute: 0, second: 0, of: start)!
            allDay = false
        }
        if let next = try? timing.repeating?.next(after: .at(start), in: zone, now: start, inclusive: true) { start = next.date(in: zone) }
        guard allDay else {
            let length = timing.minutes.map { TimeInterval($0 * 60) } ?? (card.allDay ? TimeInterval(Self.defaultMinutes * 60) : card.end.timeIntervalSince(card.start))
            return EventSentence.Times(start: start, end: start + length, allDay: false)
        }
        start = calendar.startOfDay(for: start)
        return EventSentence.Times(start: start, end: calendar.adding(days: days ?? max(calendar.days(from: card.start, to: card.end), 1), to: start), allDay: true)
    }

    private func takePlace(from title: inout String) -> String? {
        for match in title.matches(of: /(?:^|\s)(?:at|@)\s+((?:the\s+)?(\S).*?)(?=,|\s(?:with|for|on|from)\s|\s[\u{E000}-\u{F8FF}]|$)/.ignoresCase()) {
            let known = places[SearchQuery.fold(String(match.1))]
            guard known != nil || match.2.first?.isUppercase == true, !title[..<match.range.lowerBound].contains(/\blook(ing)?$/.ignoresCase()) else { continue }
            let place = known ?? String(match.1)
            title.removeSubrange(match.range)
            title = title.trimmingCharacters(in: .whitespaces)
            return place
        }
        return nil
    }

    private func guests(in title: String) -> [Contact] {
        var found: [Contact] = []
        let after = title.firstMatch(of: /(?:^|\s)with\s+(.+)$/.ignoresCase())?.1 ?? ""
        let named = after.split(separator: /,\s*|\s+(?:and|&)\s+/.ignoresCase()).compactMap { part in
            let words = part.split(separator: " ")
            return stride(from: min(words.count, Self.longestName), to: 0, by: -1).lazy.compactMap { guest(named: words.prefix($0).joined(separator: " ")) }.first
        }
        for contact in named + findNames(title).compactMap(guest) where !found.contains(where: { $0.email == contact.email }) { found.append(contact) }
        return found
    }

    private func guest(named name: String) -> Contact? {
        name.count > 1 ? SentenceCapture.guest(named: name, among: people) : nil
    }
}
