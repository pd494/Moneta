import Foundation
import NaturalLanguage

package struct Capture: Encodable {
    package enum Kind: String, CaseIterable, Encodable {
        case todo, event
    }

    package let kind: Kind
    package var todo: Todo
    package var guests: [Contact] = []
    package var unmatched: [String] = []

    package init(parsing text: String, lists: [TodoList], as chosen: Kind?, in zone: TimeZone, now: Date = .now) async throws {
        todo = try await Todo(parsing: text, lists: lists, in: zone, now: now)
        let timed: Kind = if case .at? = todo.due { .event } else { .todo }
        kind = chosen ?? timed
        switch kind {
        case .event:
            if todo.due == nil { throw HTTPError(400, "the text has no date for an event") }
        case .todo:
            try todo.validate()
        }
    }

    package func event(in zone: TimeZone) -> EventEdit {
        var edit = EventEdit()
        edit.title = todo.title
        edit.startZone = zone
        edit.guests = guests.map(\.email)
        edit.recurrence = todo.repeat.map { ["RRULE:" + $0.rule] }
        switch todo.due {
        case .day(let day)?:
            let calendar = Calendar.gregorian(zone)
            let start = calendar.date(from: day)!
            edit.allDay = true
            edit.start = start
            if let minutes = todo.estimateMinutes {
                edit.end = calendar.adding(days: minutes / minutesPerDay, to: start)
            }
        case .at(let time)?:
            edit.start = time
            edit.length = todo.estimateMinutes
        case nil:
            break
        }
        return edit
    }
}

package struct SentenceCapture: Sendable {
    let todos: Todos
    let contacts: Contacts

    package func parse(_ text: String, as kind: Capture.Kind? = nil, in zone: TimeZone) async throws -> Capture {
        var capture = try await Capture(parsing: text, lists: try await todos.lists(), as: kind, in: zone)
        guard capture.kind == .event else { return capture }
        for name in Self.personNames(in: capture.todo.title) {
            if let guest = Self.guest(named: name, among: try await contacts.search(name)) {
                capture.guests.append(guest)
            } else {
                capture.unmatched.append(name)
            }
        }
        return capture
    }

    static func personNames(in text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var names: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if tag == .personalName { names.append(String(text[range])) }
            return true
        }
        return names
    }

    static func guest(named name: String, among contacts: [Contact]) -> Contact? {
        let wanted = words(of: name)
        let matches = contacts.filter { wanted.isSubset(of: words(of: $0.name ?? "")) }
        return Set(matches.map(\.person)).count == 1 ? matches[0] : nil
    }

    private static func words(of name: String) -> Set<String> {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return Set(plain.split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }
}
