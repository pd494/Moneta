import SwiftUI

struct JumpToDate: View {
    @State var day: Date
    let jump: (Date) -> Void

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = Calendar.current.component(.weekday, from: start(of: 0, step: 7))
        return calendar
    }

    var body: some View {
        DatePicker("Go to date", selection: $day, displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .tint(.violet)
            .frame(width: 320)
            .padding(12)
            .onChange(of: day) { jump(day) }
            .environment(\.calendar, calendar)
            .environment(\.colorScheme, .light)
            .presentationCompactAdaptation(.popover)
            .presentationBackground(.white)
            .hotReload()
    }
}
