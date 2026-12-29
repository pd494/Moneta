import SwiftUI

struct ThemePicker: View {
    @Binding var picked: Appearance

    var body: some View {
        SettingGroup("Theme") {
            ForEach(Appearance.allCases, id: \.self) { theme in
                SettingPick(title: theme.name, on: theme == picked) { picked = theme }
            }
        }
        .sensoryFeedback(.selection, trigger: picked)
        .hotReload()
    }
}
