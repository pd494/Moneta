import Moneta
import SwiftUI

struct ZonePicker: View {
    private static let recentKey = "recentZones"
    private static let mostRecent = 3

    let query: String
    let search: ZoneSearch?
    let picked: TimeZone
    let own: TimeZone
    let accent: Color
    let pick: (TimeZone) -> Void

    var body: some View {
        let found = search?.places(matching: query) ?? []
        LazyVStack(alignment: .leading, spacing: 0) {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                ForEach(suggested, content: row)
                Text("All time zones")
                    .font(.text(13, weight: 600))
                    .foregroundStyle(Color.soft)
                    .padding(.horizontal, 6)
                    .padding(.top, 22)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
            } else if found.isEmpty, search != nil {
                RowText("No time zones found", on: false).padding(.horizontal, 6).padding(.vertical, 10)
            }
            ForEach(found, content: row)
        }
        .hotReload()
    }

    private var suggested: [ZoneSearch.Place] {
        let recent = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
        var seen: Set<String> = []
        return ([.current, own, picked] + recent.compactMap(TimeZone.init(identifier:)))
            .filter { seen.insert($0.identifier).inserted }
            .map { ZoneSearch.Place($0) }
    }

    private func row(_ place: ZoneSearch.Place) -> some View {
        let here = place.zone.identifier == TimeZone.current.identifier ? "Your phone" : place.country
        let note = [here, ZoneSearch.offset(of: place.zone, at: .now)].compactMap { $0 }.joined(separator: " \u{00B7} ")
        return Choice(title: place.city, note: note, detail: EventForm.clock(.now, in: place.zone), on: place.zone.identifier == picked.identifier, accent: accent) {
            pick(place.zone)
        }
    }

    static func remember(_ zone: TimeZone) {
        let recent = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
        UserDefaults.standard.set(Array(([zone.identifier] + recent.filter { $0 != zone.identifier }).prefix(mostRecent)), forKey: recentKey)
    }
}
