import Foundation

extension Todo {
    init?(_ id: TodoID, body: RecordBody) {
        guard let title = body["title"]?.string,
              let list = body["listId"]?.string.flatMap(TodoListID.init),
              let order = body["orderKey"]?.string.flatMap(OrderKey.init) else { return nil }
        self.init(
            id: id, list: list, order: order, title: title,
            notes: body["notes"]?.string.flatMap { $0.isEmpty ? nil : $0 },
            due: body["due"]?.object.flatMap(TodoDue.init(record:)),
            estimate: body["estimateMinutes"]?.integer.map { .seconds($0 * 60) },
            completedAt: body["completedAt"]?.instant,
            repeat: body["repeat"]?.object.flatMap(TodoRepeat.init(record:)),
            source: body["source"]?.object.flatMap(IssueLink.init(record:))
        )
    }

    var recordBody: RecordBody {
        [
            "title": .string(title),
            "notes": .string(notes ?? ""),
            "listId": .string(list.rawValue),
            "orderKey": .string(order.rawValue),
            "due": due?.record ?? .null,
            "estimateMinutes": estimate.map { .integer(Int($0.components.seconds / 60)) } ?? .null,
            "completedAt": completedAt.map(JSONValue.instant) ?? .null,
            "repeat": self.repeat?.record ?? .null,
            "source": source?.record ?? .null,
        ]
    }
}

extension TodoList {
    init?(_ id: TodoListID, body: RecordBody) {
        guard let name = body["name"]?.string, let order = body["orderKey"]?.string.flatMap(OrderKey.init) else { return nil }
        self.init(id: id, name: name, order: order)
    }

    var recordBody: RecordBody {
        ["name": .string(name), "orderKey": .string(order.rawValue), "archived": .bool(false)]
    }
}

private extension TodoDue {
    init?(record: [String: JSONValue]) {
        if let day = record["day"]?.string.flatMap(CivilDate.init) {
            self = .day(day)
        } else if let instant = record["at"]?.instant {
            self = .at(instant)
        } else {
            return nil
        }
    }

    var record: JSONValue {
        switch self {
        case .day(let day): .object(["day": .string(day.description)])
        case .at(let instant): .object(["at": .instant(instant)])
        }
    }
}

private extension TodoRepeat {
    static let ruleStart = EventTime.allDay(DayRange(day: CivilDate(year: 2001, month: 1, day: 1)!))

    init?(record: [String: JSONValue]) {
        switch record["kind"]?.string {
        case "afterCompletion":
            guard let days = record["days"]?.integer else { return nil }
            self = .afterCompletion(days: days)
        case "schedule":
            guard let text = record["rule"]?.string,
                  let rule = (try? RFC5545.parse(["RRULE:" + text], start: Self.ruleStart))?.rule else { return nil }
            self = .schedule(rule)
        default:
            return nil
        }
    }

    var record: JSONValue {
        switch self {
        case .afterCompletion(let days):
            return .object(["kind": .string("afterCompletion"), "days": .integer(days)])
        case .schedule(let rule):
            let line = (try? Recurrence(rule: rule)).flatMap { RFC5545.format($0, start: Self.ruleStart).first } ?? ""
            return .object(["kind": .string("schedule"), "rule": .string(String(line.trimmingPrefix("RRULE:")))])
        }
    }
}

private extension IssueLink {
    init?(record: [String: JSONValue]) {
        guard let provider = record["provider"]?.string.flatMap(Provider.init(rawValue:)),
              let ref = record["ref"]?.string,
              let url = record["url"]?.string.flatMap(URL.init(string:)),
              let title = record["title"]?.string,
              let state = record["state"]?.string.flatMap(State.init(rawValue:)),
              let closeOnDone = record["closeOnDone"]?.bool else { return nil }
        self.init(provider: provider, ref: ref, url: url, title: title, state: state, closeOnDone: closeOnDone)
    }

    var record: JSONValue {
        .object([
            "provider": .string(provider.rawValue), "ref": .string(ref), "url": .string(url.absoluteString),
            "title": .string(title), "state": .string(state.rawValue), "closeOnDone": .bool(closeOnDone),
        ])
    }
}
