import Foundation

public struct ZoneSearch: Sendable {
    public struct Place: Identifiable, Hashable, Sendable {
        public let zone: TimeZone
        public let city: String
        public let country: String?

        public var id: String { zone.identifier }

        public init(_ zone: TimeZone, locale: Locale = .current) {
            self.zone = zone
            let name = zone.identifier.split(separator: "/").last ?? "UTC"
            city = ["GMT", "UCT", "Zulu", "Universal"].contains(name) ? "UTC" : String(name.replacing("_", with: " "))
            country = zoneCountries[zone.identifier].flatMap(locale.localizedString(forRegionCode:))
        }
    }

    private struct Entry {
        let place: Place
        let city: String
        let words: String
        let abbreviation: String?
        let knownAs: Set<String>
    }

    private static let utc = "Etc/UTC"
    private let entries: [Entry]

    public init(locale: Locale = .current, now: Date = .now) {
        let zones = (zoneCountries.keys + [Self.utc]).compactMap(TimeZone.init(identifier:))
        let standardNames = Dictionary(zones.map { ($0.localizedName(for: .standard, locale: locale), $0.identifier) }) { first, _ in first }
        var knownAs: [String: Set<String>] = [Self.utc: ["utc", "gmt"]]
        for (abbreviation, identifier) in TimeZone.abbreviationDictionary where !["GMT", "UTC"].contains(abbreviation) {
            let listed = zoneCountries[identifier] != nil ? identifier
                : TimeZone(identifier: identifier).flatMap { standardNames[$0.localizedName(for: .standard, locale: locale)] }
            if let listed { knownAs[listed, default: []].insert(abbreviation.lowercased()) }
        }
        entries = zones.map { zone in
            let place = Place(zone, locale: locale)
            let names = [place.city, place.country, zone.localizedName(for: .generic, locale: locale), Self.offset(of: zone, at: now)]
            return Entry(
                place: place, city: Self.folded(place.city), words: " " + Self.folded(names.compactMap(\.self).joined(separator: " ")),
                abbreviation: zone.abbreviation(for: now)?.lowercased(), knownAs: knownAs[zone.identifier, default: []])
        }
        .sorted { $0.city < $1.city }
    }

    public static func city(_ identifier: String) -> String { TimeZone(identifier: identifier).map { Place($0).city } ?? identifier }

    @concurrent public static func load() async -> ZoneSearch { ZoneSearch() }

    public func places(matching query: String) -> [Place] {
        let typed = Self.folded(query.trimmingCharacters(in: .whitespaces))
        guard !typed.isEmpty else { return entries.map(\.place) }
        let ranks: [(Entry) -> Bool] = [
            { $0.knownAs.contains(typed) },
            { $0.abbreviation == typed },
            { $0.city.hasPrefix(typed) },
            { $0.words.contains(" " + typed) },
        ]
        let ranked = Dictionary(grouping: entries) { entry in ranks.firstIndex { $0(entry) } ?? ranks.count }
        return ranks.indices.flatMap { ranked[$0] ?? [] }.map(\.place)
    }

    public static func offset(of zone: TimeZone, at date: Date) -> String {
        let minutes = zone.secondsFromGMT(for: date) / 60
        guard minutes != 0 else { return "GMT" }
        let (hours, rest) = abs(minutes).quotientAndRemainder(dividingBy: 60)
        return "GMT" + (minutes < 0 ? "-" : "+") + "\(hours)" + (rest == 0 ? "" : String(format: ":%02d", rest))
    }

    private static func folded(_ text: String) -> String {
        SearchQuery.fold(text).replacing("-", with: " ").replacing("\u{2019}", with: "'")
    }
}

extension Date {
    public func keepingWallTime(from old: TimeZone, to new: TimeZone) -> Date {
        let wall = Placement(start: self, zone: old, allDay: false).wall(self)
        return Placement(start: self, zone: new, allDay: false).instant(wall)
    }
}
