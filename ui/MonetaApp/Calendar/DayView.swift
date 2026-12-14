import SwiftUI

struct DayView: View {
    private static let mark: CGFloat = 34
    private static let dot: CGFloat = 4

    @Binding var selected: Date

    var body: some View {
        VStack(spacing: 0) {
            strip
            TimeGrid(selected: $selected, step: 1)
        }
        .hotReload()
    }

    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(week(of: selected), id: \.self) { day in
                Button {
                    selected = day
                } label: {
                    cell(day)
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.cardInk.opacity(0.08))
                .frame(height: 0.5)
        }
    }

    private func cell(_ day: Date) -> some View {
        let isSelected = Calendar.current.isDate(day, inSameDayAs: selected)
        let isToday = Calendar.current.isDateInToday(day)
        return VStack(spacing: 4) {
            Text(day.formatted(.dateTime.weekday(.narrow)))
                .font(.allo(11, weight: 600))
                .foregroundStyle(Color.muted)
            Text(day.formatted(.dateTime.day()))
                .font(.allo(16, weight: 600))
                .monospacedDigit()
                .foregroundStyle(isSelected ? Color.white : isToday ? Color.violet : isFirstOfMonth(day) ? Color.nowLine : Color.cardInk)
                .frame(width: Self.mark, height: Self.mark)
                .background {
                    if isSelected {
                        Circle()
                            .fill(isToday ? Color.violet : Color.cardInk)
                    } else if isFirstOfMonth(day) {
                        Circle().fill(Color.firstDay)
                    }
                }
            HStack(spacing: 2) {
                ForEach(sampleEvents(on: day).prefix(3), id: \.self) { event in
                    Circle()
                        .fill(event.tone.faint)
                        .frame(width: Self.dot, height: Self.dot)
                }
            }
            .frame(height: Self.dot)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }
}
