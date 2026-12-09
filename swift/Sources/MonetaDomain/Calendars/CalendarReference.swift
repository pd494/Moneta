public enum CalendarLookupError: Error, Sendable, Hashable, CustomStringConvertible {
    case notFound(String)
    case ambiguous(String, matches: [String])

    public var description: String {
        switch self {
        case .notFound(let reference): "No calendar matches \"\(reference)\"."
        case .ambiguous(let reference, let matches):
            "\"\(reference)\" matches several calendars: \(matches.joined(separator: ", ")). Use an id."
        }
    }
}

extension Collection where Element == CalendarEntry {
    public func resolving(_ reference: String?) throws(CalendarLookupError) -> CalendarEntry {
        guard let reference, reference.lowercased() != "primary" else {
            guard let primary = first(where: \.isPrimary) else { throw .notFound("primary") }
            return primary
        }
        if let byID = first(where: { $0.id.remote == reference }) { return byID }
        let byName = filter { $0.name.lowercased() == reference.lowercased() }
        guard let match = byName.first else { throw .notFound(reference) }
        guard byName.count == 1 else { throw .ambiguous(reference, matches: byName.map(\.id.remote)) }
        return match
    }
}
