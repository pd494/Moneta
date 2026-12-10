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

    package init(parsing text: String, lists: [TodoList], as chosen: Kind?) throws {
        todo = try Todo(parsing: text, lists: lists, keepLongRange: chosen != .todo)
        let timed: Kind = if case .at? = todo.due { .event } else { .todo }
        kind = chosen ?? timed
        if kind == .event, todo.due == nil { throw HTTPError(400, "the text has no date for an event") }
        if kind == .todo, todo.estimateMinutes ?? 0 > maxEstimate { todo.estimateMinutes = nil }
    }

    package var event: EventEdit {
        var edit = EventEdit()
        edit.title = todo.title
        edit.length = todo.estimateMinutes
        edit.startZone = NSTimeZone.default
        edit.guests = guests.map(\.email)
        edit.recurrence = todo.repeat.map { ["RRULE:" + $0.rule] }
        switch todo.due {
        case .day(let day)?:
            edit.allDay = true
            edit.start = day
            if let minutes = todo.estimateMinutes {
                edit.end = Calendar.gregorian(NSTimeZone.default).adding(days: minutes / 1440, to: day)
                edit.length = nil
            }
        case .at(let time)?:
            edit.start = time
        case nil:
            break
        }
        return edit
    }
}

extension Moneta {
    package func capture(_ text: String, as kind: Capture.Kind? = nil) async throws -> Capture {
        var capture = try Capture(parsing: text, lists: try await todoLists(), as: kind)
        guard capture.kind == .event else { return capture }
        for name in personNames(in: capture.todo.title) {
            if let guest = guest(named: name, among: try await contacts(matching: name)) {
                capture.guests.append(guest)
            } else {
                capture.unmatched.append(name)
            }
        }
        return capture
    }
}

func personNames(in text: String) -> [String] {
    let tagger = NLTagger(tagSchemes: [.nameType])
    tagger.string = text
    var names: [String] = []
    tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
        if tag == .personalName { names.append(String(text[range])) }
        return true
    }
    return names
}

func guest(named name: String, among contacts: [Contact]) -> Contact? {
    let wanted = words(of: name)
    let matches = contacts.filter { wanted.isSubset(of: words(of: $0.name ?? "")) }
    return Set(matches.map(\.person)).count == 1 ? matches[0] : nil
}

private func words(of name: String) -> Set<String> {
    let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    return Set(plain.split { !$0.isLetter && !$0.isNumber }.map(String.init))
}
