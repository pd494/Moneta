import SwiftUI

struct JumpToDate: View {
    @State var day: Date
    let jump: (Date) -> Void

    var body: some View {
        DatePicker("Go to date", selection: $day, displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .tint(.violet)
            .frame(width: 320)
            .padding(12)
            .onChange(of: day) { jump(day) }
            .environment(\.colorScheme, .light)
            .presentationCompactAdaptation(.popover)
            .hotReload()
    }
}
