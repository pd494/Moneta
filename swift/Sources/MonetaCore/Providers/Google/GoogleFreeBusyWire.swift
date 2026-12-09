import Foundation

enum GoogleFreeBusyWrite {
    static func body(_ query: FreeBusyQuery) -> Data {
        let object: [String: Any] = [
            "timeMin": query.window.start.formatted(.iso8601),
            "timeMax": query.window.end.formatted(.iso8601),
            "items": query.subjects.map { ["id": $0.remote] },
        ]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}

struct GoogleFreeBusyReply {
    let entries: [FreeBusyEntry]

    init(json: Data, for query: FreeBusyQuery) throws(ProviderError) {
        let calendars = try GoogleJSON.decode(ReplyWire.self, from: json).calendars ?? [:]
        entries = query.subjects.map { subject in
            FreeBusyEntry(subject: subject, outcome: calendars[subject.remote]?.outcome ?? .unavailable(.other("Google sent no answer.")))
        }
    }
}

private struct ReplyWire: Decodable {
    let calendars: [String: CalendarWire]?
}

private struct CalendarWire: Decodable {
    struct Block: Decodable {
        let start: String
        let end: String

        var interval: DateInterval? {
            guard let from = Self.instant(start), let to = Self.instant(end), to >= from else { return nil }
            return DateInterval(start: from, end: to)
        }

        private static func instant(_ text: String) -> Date? {
            (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }
    }

    struct Failure: Decodable { let reason: String }

    let busy: [Block]?
    let errors: [Failure]?

    var outcome: FreeBusyOutcome {
        guard let reason = errors?.first?.reason else { return .busy((busy ?? []).compactMap(\.interval)) }
        return switch reason {
        case "notFound": .unavailable(.notFound)
        case "groupTooBig": .unavailable(.groupTooBig)
        case "tooManyCalendarsRequested": .unavailable(.tooManyCalendarsRequested)
        default: .unavailable(.other(reason))
        }
    }
}
