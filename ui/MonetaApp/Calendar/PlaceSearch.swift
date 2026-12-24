import MapKit
import SwiftUI

struct PlaceSearch<Trailing: View>: View {
    private var limit: Int { 4 }

    @Binding var location: String
    @Binding var query: String
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let close: () -> Void
    let trailing: Trailing
    @State private var finder = PlaceFinder()

    init(location: Binding<String>, query: Binding<String>, accent: Color, focus: FocusState<EventEditor.Field?>.Binding,
         close: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        _location = location
        _query = query
        self.accent = accent
        self.focus = focus
        self.close = close
        self.trailing = trailing()
    }

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let places = places
        VStack(alignment: .leading, spacing: 0) {
            Line(symbol: "mappin.and.ellipse", tint: accent) {
                HStack(spacing: 10) {
                    InlineField(text: $query, prompt: "Add a place", accent: accent, focus: focus, field: .place)
                        .submitLabel(.done)
                        .onReturn(in: $query) { text in
                            let clean = text.trimmingCharacters(in: .whitespaces)
                            if clean.isEmpty { query = ""; close() } else { pick(clean) }
                        }
                    if !query.isEmpty || !location.isEmpty {
                        Button { if query.isEmpty { location = "" } else { query = "" } } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.hint)
                                .frame(width: 32, height: 32)
                                .contentShape(.rect)
                        }
                        .frame(width: 24, height: 24)
                        .accessibilityLabel(query.isEmpty ? "Remove place" : "Clear search")
                    }
                    trailing
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                if !typed.isEmpty && typed != location {
                    OptionRow(title: "Use \u{201C}\(typed)\u{201D}", ink: accent) {
                        Image(systemName: "return").font(.system(size: 14, weight: .bold)).foregroundStyle(accent)
                    } action: { pick(typed) }
                }
                ForEach(places, id: \.self) { location in
                    let place = EventForm.Place(location)
                    OptionRow(title: place.name, detail: place.detail) {
                        Image(systemName: "mappin").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.soft)
                    } action: { pick(location) }
                        .transition(.opacity)
                }
            }
            .padding(.top, -8)
        }
        .animation(.easeOut(duration: 0.15), value: places)
        .onChange(of: query, initial: true) { _, typed in finder.search(typed) }
        .hotReload()
    }

    private var places: [String] {
        guard query.isEmpty || query != location else { return [] }
        let found = query.trimmingCharacters(in: .whitespaces).isEmpty ? recent : suggested
        var seen: Set<String> = [location]
        return Array(found.filter { seen.insert($0).inserted }.prefix(limit))
    }

    private var recent: [String] {
        eventStore.loaded.events.compactMap(\.location).filter { !$0.isEmpty && !$0.hasPrefix("http") }.reversed()
    }

    private var suggested: [String] {
        finder.results.map { $0.detail.isEmpty ? $0.title : "\($0.title), \($0.detail)" }
    }

    private func pick(_ value: String) {
        location = value
        query = value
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
