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
        let homes = listed.map(\.account).reduce(into: [String?]()) { if !$0.contains($1) { $0.append($1) } }
        SettingPage(title: "Calendars") {
            ForEach(homes, id: \.self) { home in
                SettingGroup(accountStore.accounts.first { $0.id == home }?.email ?? "Your calendars", inset: CalendarLine.inset) {
                    ForEach(Self.ordered(listed.filter { $0.account == home })) { CalendarLine(calendar: $0) }
                    if home == homes.first { ForEach(arriving) { CalendarName(calendar: $0, on: true).settingRow().opacity(0.4) } }
                }
            }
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

    private static func ordered(_ calendars: [CalendarListEntry]) -> [CalendarListEntry] {
        calendars.filter { $0.primary == true } + calendars.filter { $0.owned && $0.primary != true } + calendars.filter { !$0.owned && $0.primary != true }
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
    static let inset = 30 + CalendarCheck.size

    let calendar: CalendarListEntry

    var body: some View {
        let on = eventStore.isShown(calendar), name = EventStore.label(calendar)
        HStack(spacing: 0) {
            Button { eventStore.toggle(calendar) } label: { CalendarName(calendar: calendar, on: on).settingRow().contentShape(.rect) }
                .buttonStyle(PressStyle())
                .accessibilityLabel(name)
                .accessibilityValue(on ? "Shown" : "Hidden")
                .accessibilityAddTraits(.isToggle)
            NavigationLink { CalendarDetails(calendar) } label: {
                Image(systemName: "ellipsis")
                    .font(.symbol(15, weight: .bold))
                    .foregroundStyle(Color.soft)
                    .padding(.trailing, 16)
                    .frame(minWidth: 52, maxHeight: .infinity, alignment: .trailing)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Details of \(name)")
        }
        .fixedSize(horizontal: false, vertical: true)
        .hotReload()
    }
}

private struct CalendarName: View {
    let calendar: CalendarListEntry
    let on: Bool

    var body: some View {
        HStack(spacing: 14) {
            CalendarCheck(tone: Tone(hex: calendar.backgroundColor), on: on)
            SettingWords(title: EventStore.label(calendar)).lineLimit(2).opacity(on ? 1 : 0.5).frame(maxWidth: .infinity, alignment: .leading)
        }
        .animation(.easeOut(duration: 0.15), value: on)
        .hotReload()
    }
}

struct CalendarCheck: View {
    static let size: CGFloat = 26
    static let corner: CGFloat = 9

    let tone: Tone
    let on: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        shape
            .fill(tone.faint.opacity(on ? 1 : 0))
            .overlay { shape.strokeBorder(tone.faint, lineWidth: 2) }
            .overlay {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(tone.onFaint)
                    .opacity(on ? 1 : 0)
                    .scaleEffect(on ? 1 : 0.6)
            }
            .frame(width: Self.size, height: Self.size)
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
            .padding(.horizontal, 16)
            .hotReload()
    }
}
