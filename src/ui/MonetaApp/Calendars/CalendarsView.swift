import Moneta
import SwiftUI

struct CalendarsSheet: View {
    var body: some View {
        NavigationStack { CalendarsView() }
            .tint(Color.cardInk)
            .overlay(alignment: .bottom) { failure }
            .animation(.spring(duration: 0.35, bounce: 0.2), value: eventStore.failure)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .hotReload()
    }

    @ViewBuilder private var failure: some View {
        if let message = eventStore.failure {
            Toast(text: message, shown: .seconds(3), trigger: message) { eventStore.failure = nil }.padding(.bottom, 12)
        }
    }
}

struct CalendarsView: View {
    @State private var address = ""

    var body: some View {
        let listed = eventStore.loaded.calendars, arriving = calendarStore.arriving
        SettingPage(title: "Calendars") {
            section("My calendars", listed.filter { $0.primary == true } + listed.filter { $0.owned && $0.primary != true }, arriving.filter(\.owned))
            section("Other calendars", listed.filter { !$0.owned && $0.primary != true }, arriving.filter { !$0.owned })
            if calendarStore.canAdd {
                SettingGroup {
                    NavigationLink { NewCalendar() } label: { SettingLinkLine(title: "New calendar") }.buttonStyle(RowPress())
                    NavigationLink { AddCalendar(address: $address) } label: { SettingLinkLine(title: "Add a calendar") }.buttonStyle(RowPress())
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: listed.map(\.id) + arriving.map(\.id))
        .hotReload()
    }

    @ViewBuilder private func section(_ title: String, _ listed: [CalendarListEntry], _ arriving: [CalendarListEntry]) -> some View {
        if !listed.isEmpty || !arriving.isEmpty {
            SettingGroup(title) {
                ForEach(listed) { CalendarLine(calendar: $0) }
                ForEach(arriving) { CalendarName(calendar: $0).settingRow().opacity(0.4) }
            }
        }
    }
}

struct SectionTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.text(13, weight: 600))
            .foregroundStyle(Color.muted)
            .accessibilityAddTraits(.isHeader)
            .hotReload()
    }
}

struct CalendarLine: View {
    let calendar: CalendarListEntry

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink { CalendarDetails(calendar) } label: {
                HStack(spacing: 8) {
                    CalendarName(calendar: calendar)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.symbol(12, weight: .bold)).foregroundStyle(Color.soft)
                }
                .frame(minHeight: 34)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Details of \(EventStore.label(calendar))")
            Toggle(EventStore.label(calendar), isOn: Binding { eventStore.isShown(calendar) } set: { _ in eventStore.toggle(calendar) })
                .labelsHidden()
                .settingSwitch()
        }
        .settingRow()
        .sensoryFeedback(.selection, trigger: eventStore.isShown(calendar))
        .hotReload()
    }
}

private struct CalendarName: View {
    let calendar: CalendarListEntry

    var body: some View {
        HStack(spacing: 10) {
            ColorDot(tone: Tone(hex: calendar.backgroundColor), size: 9, checked: false)
            SettingWords(title: EventStore.label(calendar)).lineLimit(2)
        }
        .hotReload()
    }
}

struct ColorDot: View {
    let tone: Tone
    let size: CGFloat
    let checked: Bool

    var body: some View {
        Circle()
            .fill(tone.faint)
            .overlay {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(tone.onFaint)
                    .opacity(checked ? 1 : 0)
            }
            .frame(width: size, height: size)
            .animation(.easeOut(duration: 0.15), value: checked)
            .hotReload()
    }
}

struct Caption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.text(13, weight: 400))
            .foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .hotReload()
    }
}
