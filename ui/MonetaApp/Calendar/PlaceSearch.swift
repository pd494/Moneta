import MapKit
import SwiftUI

struct PlaceSearch: View {
    private static let limit = 4

    @Binding var location: String
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    @State private var query = ""
    @State private var finder = PlaceFinder()

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 10) {
            InlineField(text: $query, prompt: "Search places", accent: accent, focus: focus, field: .place)
                .submitLabel(.done)
                .onSubmit { if !typed.isEmpty { pick(typed) } }
            Flow(spacing: 7) {
                if !location.isEmpty {
                    Chip(location, on: true, accent: accent) { location = "" }
                }
                if !typed.isEmpty && typed != location {
                    Chip("Use \u{201C}\(typed)\u{201D}", accent: accent) { pick(typed) }
                }
                ForEach(places, id: \.self) { place in
                    Chip(place, accent: accent) { pick(place) }
                }
            }
        }
        .onChange(of: query, initial: true) { _, typed in finder.search(typed) }
        .hotReload()
    }

    private var places: [String] {
        let found = query.trimmingCharacters(in: .whitespaces).isEmpty
            ? Array(eventStore.loaded.events.compactMap(\.location).filter { !$0.isEmpty && !$0.hasPrefix("http") }.reversed())
            : finder.results.map { $0.detail.isEmpty ? $0.title : "\($0.title), \($0.detail)" }
        var seen: Set<String> = [location]
        return Array(found.filter { seen.insert($0).inserted }.prefix(Self.limit))
    }

    private func pick(_ value: String) {
        location = value
        query = ""
    }
}

@MainActor @Observable private final class PlaceFinder: NSObject, MKLocalSearchCompleterDelegate {
    var results: [(title: String, detail: String)] = []
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.resultTypes = [.pointOfInterest, .address]
        completer.delegate = self
    }

    func search(_ text: String) {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return results = [] }
        completer.queryFragment = typed
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let found = completer.results.map { ($0.title, $0.subtitle) }
        MainActor.assumeIsolated { results = found }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {}
}
