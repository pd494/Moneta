import MapKit
import Moneta
import SwiftUI

struct PlaceSearch<Trailing: View>: View {
    private var limit: Int { 4 }

    @Binding var location: String
    @Binding var query: String
    let prompt: String
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let close: () -> Void
    @ViewBuilder let trailing: Trailing
    @State private var finder = PlaceFinder()

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let places = places, place = MeetingLink.remove(from: location)
        VStack(alignment: .leading, spacing: 0) {
            Line(symbol: "mappin.and.ellipse", tint: accent) {
                HStack(spacing: 10) {
                    InlineField(text: $query, prompt: prompt, accent: accent, focus: focus, field: .place)
                        .submitLabel(.done)
                        .onReturn(in: $query) { text in
                            let clean = text.trimmingCharacters(in: .whitespaces)
                            if clean.isEmpty { query = ""; close() } else { pick(clean) }
                        }
                    if !query.isEmpty || !place.isEmpty {
                        ClearButton(label: query.isEmpty ? "Remove place" : "Clear search") { if query.isEmpty { location = MeetingLink.keep(from: location, in: "") } else { query = "" } }
                            .frame(width: 24, height: 24)
                    }
                    trailing
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                if !typed.isEmpty && typed != place {
                    OptionRow(title: "Use \u{201C}\(typed)\u{201D}", ink: accent) {
                        Image(systemName: "return").font(.symbol(14, weight: .bold)).foregroundStyle(accent)
                    } action: { pick(typed) }
                }
                ForEach(places, id: \.self) { location in
                    let place = EventForm.Place(location)
                    OptionRow(title: place.name, detail: place.detail) {
                        Image(systemName: "mappin").font(.symbol(15, weight: .bold)).foregroundStyle(Color.soft)
                    } action: { pick(location) }
                        .transition(.opacity)
                }
            }
            .padding(.top, -8)
        }
        .animation(.fade, value: places)
        .onChange(of: query, initial: true) { _, typed in finder.search(typed) }
        .hotReload()
    }

    private var places: [String] {
        let place = MeetingLink.remove(from: location)
        guard query.isEmpty || query != place else { return [] }
        let found = query.trimmingCharacters(in: .whitespaces).isEmpty ? recent : suggested
        var seen: Set<String> = [place]
        return Array(found.filter { seen.insert($0).inserted }.prefix(limit))
    }

    private var recent: [String] {
        eventStore.loaded.events.compactMap { $0.location.map(MeetingLink.remove) }.filter { !$0.isEmpty && !$0.hasPrefix("http") }.reversed()
    }

    private var suggested: [String] {
        finder.results.map { $0.detail.isEmpty ? $0.title : "\($0.title), \($0.detail)" }
    }

    private func pick(_ value: String) {
        location = MeetingLink.keep(from: location, in: MeetingLink.complete(value))
        query = MeetingLink.remove(from: location)
        close()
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
