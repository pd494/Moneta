import SwiftUI

struct ThemePicker: View {
    @Binding var picked: Appearance

    var body: some View {
        SettingChoiceCard("Theme") {
            ForEach(Appearance.allCases, id: \.self) { theme in
                Choice(title: theme.name, last: theme == Appearance.allCases.last, on: theme == picked, accent: .violetInk) { picked = theme }
            }
        }
        .sensoryFeedback(.selection, trigger: picked)
        .hotReload()
    }
}
