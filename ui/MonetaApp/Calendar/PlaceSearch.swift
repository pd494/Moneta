import MapKit
import SwiftUI

struct PlaceSearch: View {
    @Binding var location: String
    let limit: Int
    let filled: Bool
    var focus: FocusState<EventEditor.Field?>.Binding
    let done: () -> Void
    @State private var query = ""
    @State private var finder = PlaceFinder()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: EventEditor.gap) {
                Image(systemName: "mappin")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.rowIcon)
                    .frame(width: EventEditor.column)
                    .accessibilityHidden(true)
                TextField("", text: $query, prompt: Text("Search places").foregroundStyle(Color.hint))
                    .font(.allo(15, weight: 500))
                    .foregroundStyle(Color.cardInk)
                    .tint(Color.violet)
                    .submitLabel(.done)
                    .focused(focus, equals: .place)
                    .onSubmit {
                        let typed = query.trimmingCharacters(in: .whitespaces)
                        if !typed.isEmpty { pick(typed) }
                    }
                    .frame(height: 32)
                Button("Done", action: done)
                    .font(.allo(14.5, weight: 650))
                    .foregroundStyle(Color.violet)
                    .padding(.horizontal, 6)
                    .frame(height: 32)
            }
            .padding(.vertical, filled ? 6 : 4)
            .padding(.leading, filled ? 12 : 0)
            .padding(.trailing, filled ? 8 : 6)
            .background(filled ? Color.field : Color.violetRow, in: .rect(cornerRadius: filled ? 18 : 12, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                let typed = query.trimmingCharacters(in: .whitespaces)
                if !typed.isEmpty { place("Use “\(typed)”", detail: nil, value: typed, typed: true) }
                ForEach(Array(places.prefix(limit).enumerated()), id: \.offset) { _, place in
                    self.place(place.title, detail: place.detail, value: place.detail.isEmpty ? place.title : "\(place.title), \(place.detail)", typed: false)
                }
            }
            .padding(.leading, filled ? 0 : EventEditor.column + EventEditor.gap)
            .padding(.top, filled ? 6 : 2)
            .padding(.bottom, 4)
        }
        .onAppear {
            query = location
            focus.wrappedValue = .place
        }
        .onChange(of: query, initial: true) { _, typed in finder.search(typed) }
        .hotReload()
    }

    private var places: [(title: String, detail: String)] {
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else { return finder.results }
        var seen = Set<String>()
        return eventStore.loaded.events
            .compactMap(\.location)
            .filter { !$0.isEmpty && !$0.hasPrefix("http") && seen.insert($0).inserted }
            .suffix(limit * 3)
            .reversed()
            .map { location in
                let parts = location.split(separator: ",", maxSplits: 1)
                return (String(parts[0]), parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "")
            }
    }

    private func place(_ title: String, detail: String?, value: String, typed: Bool) -> some View {
        Button { pick(value) } label: {
            HStack(spacing: 12) {
                Image(systemName: "mappin")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(typed ? Color.soft : Color.violet)
                    .frame(width: 32, height: 32)
                    .background(typed ? Color.button : Color(0xECEAFB), in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.allo(15.5, weight: 550)).foregroundStyle(Color.cardInk).lineLimit(1)
                    if let detail, !detail.isEmpty { Text(detail).font(.allo(12.5, weight: 500)).foregroundStyle(Color.soft).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }

    private func pick(_ value: String) {
        location = value
        done()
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
