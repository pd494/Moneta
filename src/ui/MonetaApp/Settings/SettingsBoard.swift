import Moneta
import SwiftUI

struct SettingsBoard: View {
    private struct Picks: Equatable {
        let shown: [String: Bool]
        let home: String?
        let weekStart: WeekStart
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let calendars = eventStore.loaded.calendars
        VStack(alignment: .leading, spacing: 24) {
            if !calendars.isEmpty {
                section("Calendars", value: "\(calendars.count(where: eventStore.isShown)) of \(calendars.count)") {
                    Wrap { ForEach(calendars, id: \.id, content: pill) }
                }
            }
            if let home = eventStore.home {
                section("New events go to", value: EventStore.label(home)) {
                    Wrap(spacing: 2) { ForEach(eventStore.writable, id: \.id) { swatch($0, on: $0.id == home.id) } }.padding(.leading, -5)
                }
            }
            section("Week starts on", value: eventStore.weekStart.name) { week }
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .sensoryFeedback(.selection, trigger: Picks(shown: eventStore.shown, home: eventStore.home?.id, weekStart: eventStore.weekStart))
        .hotReload()
    }

    private func section(_ title: String, value: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(title).font(.rowValue).foregroundStyle(Color.cardInk).layoutPriority(1)
                Spacer(minLength: 0)
                Text(value).font(.row).foregroundStyle(Color.muted).contentTransition(.numericText())
            }
            .lineLimit(1)
            content()
        }
    }

    private func pill(_ calendar: CalendarListEntry) -> some View {
        let on = eventStore.isShown(calendar)
        let tone = Tone(hex: calendar.backgroundColor)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { eventStore.toggle(calendar) }
        } label: {
            Text(EventStore.label(calendar))
                .font(.allo(14, weight: 600))
                .lineLimit(1)
                .foregroundStyle(on ? tone.onFaint : Color.muted)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(on ? tone.faint : Color.chipFill, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func swatch(_ calendar: CalendarListEntry, on: Bool) -> some View {
        let fill = Tone(hex: calendar.backgroundColor).faint
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { eventStore.setHome(calendar) }
        } label: {
            Circle()
                .fill(fill)
                .frame(width: 26, height: 26)
                .overlay { Circle().strokeBorder(.white, lineWidth: on ? 3 : 0) }
                .overlay { Circle().strokeBorder(fill, lineWidth: on ? 2 : 0).padding(-2) }
                .frame(width: 40, height: 40)
                .contentShape(.circle)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(EventStore.label(calendar))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var week: some View {
        HStack(spacing: 0) {
            ForEach(WeekStart.allCases, id: \.self) { day in
                let on = day == eventStore.weekStart
                Button {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.2)) { eventStore.setWeekStart(day) }
                } label: {
                    Text(day.letter)
                        .font(.allo(14, weight: 600))
                        .foregroundStyle(on ? .white : Color.muted)
                        .frame(width: 34, height: 34)
                        .background(on ? Color.violet : .clear, in: .circle)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(day.name)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background(Color.chipFill, in: .capsule)
    }
}
