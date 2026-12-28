import Foundation

public enum WidgetLink: Equatable, Sendable {
    case day(Date)
    case todos
    case event(String)
    case join(String)

    public var leavesCard: Bool { if case .join = self { false } else { true } }

    public init?(_ url: URL, in zone: TimeZone = .current) {
        guard url.scheme == "moneta" else { return nil }
        switch url.host() {
        case "todos":
            self = .todos
        case "day":
            let parts = url.lastPathComponent.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, let day = Calendar.gregorian(zone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
            self = .day(day)
        case "event", "join":
            guard let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value else { return nil }
            self = url.host() == "join" ? .join(id) : .event(id)
        default:
            return nil
        }
    }

    public func url(in zone: TimeZone = .current) -> URL {
        switch self {
        case .day(let day): URL(string: "moneta://day/\(Calendar.gregorian(zone).dateComponents([.year, .month, .day], from: day).text)")!
        case .todos: URL(string: "moneta://todos")!
        case .event(let id): Self.url("event", id)
        case .join(let id): Self.url("join", id)
        }
    }

    private static func url(_ host: String, _ id: String) -> URL {
        URL(string: "moneta://\(host)")!.appending(queryItems: [URLQueryItem(name: "id", value: id)])
    }
}
