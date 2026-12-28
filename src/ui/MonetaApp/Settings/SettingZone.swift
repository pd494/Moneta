import Moneta
import SwiftUI

struct SettingZone: View {
    let second: Bool
    let done: () -> Void

    var body: some View {
        let saved = second ? preferences.saved.secondZone : preferences.saved.zone
        VStack(alignment: .leading, spacing: 0) {
            Choice(
                title: second ? "None" : "Follow your iPhone", note: second ? nil : "Changes when you travel", on: saved == nil, accent: .violetInk) { choose(nil) }
            Hairline(inset: 6).padding(.vertical, 6)
            ZoneSearchList(picked: saved.flatMap(TimeZone.init(identifier:)) ?? .current) { choose($0.identifier) }
        }
        .hotReload()
    }

    private func choose(_ zone: String?) {
        if second { preferences.saved.secondZone = zone } else { preferences.saved.zone = zone }
        done()
    }
}

struct ZoneSearchList: View {
    let picked: TimeZone
    let pick: (TimeZone) -> Void
    @State private var query = ""
    @State private var zones: ZoneSearch?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Line(symbol: "magnifyingglass") {
                TextField("", text: $query, prompt: Text("Search city or country").font(.row).foregroundStyle(Color.hint))
                    .font(.rowValue)
                    .foregroundStyle(Color.cardInk)
                    .tint(.violet)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .accessibilityLabel("Search city or country")
            }
            ZonePicker(query: query, search: zones, picked: picked, own: .current, accent: .violetInk) { zone in
                ZonePicker.remember(zone)
                pick(zone)
            }
        }
        .task { zones = await ZoneSearch.load() }
        .hotReload()
    }
}
