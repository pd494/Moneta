import Moneta
import SwiftUI

struct CalendarsSheet: View {
    var body: some View {
        NavigationStack { CalendarsView() }
            .tint(Color.cardInk)
            .overlay(alignment: .bottom) { failure }
            .animation(.pop, value: eventStore.failure)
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
    @Environment(\.openURL) private var openURL

    var body: some View {
        let listed = eventStore.loaded.calendars, arriving = calendarStore.arriving
        let homes = listed.map(\.account).reduce(into: [String?]()) { if !$0.contains($1) { $0.append($1) } }
        SettingPage(title: "Calendars") {
            ForEach(homes, id: \.self) { home in
                CalendarStack(
                    title: accountStore.accounts.first { $0.id == home }?.email ?? (home == PhoneCalendars.account ? "On this iPhone" : "Your calendars"), calendars: Self.ordered(listed.filter { $0.account == home }),
                    arriving: home == homes.first ? arriving : [])
            }
            if calendarStore.canAdd {
                SettingGroup(inset: SettingIcon.inset) {
                    NavigationLink { NewCalendar() } label: { SettingAdd(title: "New calendar") }.buttonStyle(RowPress())
                    NavigationLink { AddCalendar(address: $address) } label: { SettingAdd(symbol: "link", title: "Add a calendar") }.buttonStyle(RowPress())
                }
            }
            SettingGroup {
                SettingSwitch(title: "Apple Reminders", note: "Next to your to-do categories", on: Binding { phoneReminders.on } set: { phoneReminders.show($0) })
                SettingSwitch(title: "Apple calendars", note: "From this iPhone, to look at only", on: Binding { phoneCalendars.on } set: { phoneCalendars.show($0) })
                if phoneCalendars.on && phoneCalendars.denied || phoneReminders.on && phoneReminders.denied {
                    SettingLink(title: "Moneta can't see them", value: "Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                }
            }
        }
        .animation(.change, value: listed.map(\.id) + arriving.map(\.id))
        .animation(.change, value: phoneCalendars.denied || phoneReminders.denied)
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

struct CalendarStack: View {
    let title: String
    let calendars: [CalendarListEntry]
    var arriving: [CalendarListEntry] = []

    var body: some View {
        SettingGroup(title, inset: SettingIcon.inset) {
            ForEach(calendars) { CalendarLine(calendar: $0) }
            ForEach(arriving) { CalendarName(calendar: $0, on: true).settingRow().opacity(0.5) }
        }
        .hotReload()
    }
}

private struct CalendarLine: View {
    let calendar: CalendarListEntry

    var body: some View {
        let on = eventStore.isShown(calendar), name = EventStore.label(calendar, underAccount: true)
        HStack(spacing: 0) {
            Button { eventStore.toggle(calendar) } label: { CalendarName(calendar: calendar, on: on).settingRow().contentShape(.rect) }
                .buttonStyle(PressStyle())
                .accessibilityLabel(name)
                .accessibilityValue(on ? "Shown" : "Hidden")
                .accessibilityAddTraits(.isToggle)
            if calendar.account != PhoneCalendars.account {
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
        }
        .fixedSize(horizontal: false, vertical: true)
        .animation(.fade, value: on)
        .hotReload()
    }
}

private struct CalendarName: View {
    let calendar: CalendarListEntry
    let on: Bool

    var body: some View {
        let name = EventStore.label(calendar, underAccount: true)
        HStack(spacing: 14) {
            CalendarCheck(tone: Tone(hex: calendar.backgroundColor), on: on)
            SettingWords(title: name).lineLimit(name.contains("@") && !textSize.isLarge ? 1 : 2).truncationMode(name.contains("@") ? .middle : .tail).opacity(on ? 1 : 0.65).frame(maxWidth: .infinity, alignment: .leading)
        }
        .hotReload()
    }
}

private struct CalendarCheck: View {
    private static let size: CGFloat = 24

    let tone: Tone
    let on: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        shape
            .fill(tone.faint.opacity(on ? 1 : 0))
            .overlay { shape.strokeBorder(tone.faint, lineWidth: 2) }
            .overlay {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(tone.onFaint)
                    .opacity(on ? 1 : 0)
                    .scaleEffect(on ? 1 : 0.6)
            }
            .frame(width: Self.size, height: Self.size)
            .scaleEffect(textSize.scale)
            .frame(width: SettingIcon.size, height: SettingIcon.size)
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
            .animation(.fade, value: checked)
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
