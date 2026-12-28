import SwiftUI

struct HealthSettings: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            SettingCard(footer: "Read from Apple Health. It stays on this iPhone, and only you see it.") {
                VStack(alignment: .leading, spacing: 0) {
                    row(.workouts, "Workouts", note: "Runs, rides, the gym and more")
                    Hairline(inset: 16)
                    row(.sleep, "Sleep", note: "When you slept and for how long")
                }
            }
            if healthStore.checked, !healthStore.shown.isEmpty, healthStore.entries.isEmpty {
                SettingCard(footer: "If you expected something, check in the Health app that Moneta can read it: tap your picture, then Apps.") {
                    SettingLink(title: "Nothing here yet", value: "Open Health") { openURL(URL(string: "x-apple-health://")!) }
                }
            }
            SettingCard("Fitbit and Google Health") {
                Text("In the Google Health app, go to Connections, Apps and services, and add Apple Health. Your workouts and sleep then show up here too.")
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

    private func row(_ kind: HealthEntry.Kind, _ title: String, note: String) -> some View {
        SettingSwitch(title: title, note: note, on: Binding { healthStore.shown.contains(kind) } set: { healthStore.show(kind, $0) })
    }
}
