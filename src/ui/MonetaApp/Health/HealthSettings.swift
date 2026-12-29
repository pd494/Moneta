import SwiftUI

struct HealthSettings: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            SettingCard(footer: "From Apple Health. Stays on this iPhone.") {
                VStack(alignment: .leading, spacing: 0) {
                    row(.workouts, "Workouts")
                    Hairline().padding(.horizontal, 8)
                    row(.sleep, "Sleep")
                }
            }
            if healthStore.checked, !healthStore.shown.isEmpty, healthStore.entries.isEmpty {
                SettingCard(footer: "In Health, tap your picture, then Apps, and allow Moneta.") {
                    SettingLink(title: "Nothing here yet", value: "Open Health") { openURL(URL(string: "x-apple-health://")!) }
                }
            }
            SettingCard("Fitbit and Google Health") {
                Text("In the Google Health app, open Connections, then Apps and services, and add Apple Health.")
                    .font(.row)
                    .foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
                    .settingRow()
            }
        }
        .animation(.change, value: healthStore.entries.isEmpty)
        .hotReload()
    }

    private func row(_ kind: HealthEntry.Kind, _ title: String) -> some View {
        SettingSwitch(title: title, on: Binding { healthStore.shown.contains(kind) } set: { healthStore.show(kind, $0) })
    }
}
