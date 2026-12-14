import SwiftUI

enum CalendarMode: String, CaseIterable {
    case day = "Day"
    case week = "Week"
    case month = "Month"
}

struct CalendarScreen: View {
    @State private var mode = CalendarMode.month
    @State private var selected = Calendar.current.startOfDay(for: .now)
    @State private var shown = Date.now

    var body: some View {
        VStack(spacing: 0) {
            header
            switch mode {
            case .day: DayView(selected: $selected)
            case .week: WeekView(selected: $selected)
            case .month:
                MonthView(selected: selected, shown: $shown) { day in
                    selected = day
                    mode = .day
                }
            }
        }
        .onChange(of: mode) { old, _ in
            if old == .month, !Calendar.current.isDate(selected, equalTo: shown, toGranularity: .month) {
                selected = Calendar.current.dateInterval(of: .month, for: shown)!.start
            }
        }
        .background(.white)
        .environment(\.colorScheme, .light)
        .hotReload()
    }

    private var header: some View {
        let title = mode == .month ? shown : selected
        return HStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title.formatted(.dateTime.month(.wide)))
                    .foregroundStyle(Color.cardInk)
                Text(title.formatted(.dateTime.year()))
                    .foregroundStyle(Color.muted)
            }
            .font(.allo(24, weight: 700))
            .contentTransition(.numericText())
            .animation(.spring(duration: 0.3), value: title.formatted(.dateTime.month().year()))
            Spacer()
            Button("Today") {
                selected = Calendar.current.startOfDay(for: .now)
                shown = .now
            }
            .font(.allo(14, weight: 600))
            .foregroundStyle(Color.violet)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color.violet.opacity(0.1), in: .capsule)
            .padding(.vertical, 7)
            .contentShape(.capsule)
            .buttonStyle(PressStyle())
            Menu {
                Picker("View", selection: $mode) {
                    ForEach(CalendarMode.allCases, id: \.self) { Text($0.rawValue) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(mode.rawValue)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .font(.allo(14, weight: 600))
                .foregroundStyle(Color.cardInk)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Color.cardInk.opacity(0.06), in: .capsule)
                .padding(.vertical, 7)
                .contentShape(.capsule)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 1)
    }
}
