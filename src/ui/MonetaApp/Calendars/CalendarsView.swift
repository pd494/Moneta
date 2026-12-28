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
            .environment(\.colorScheme, .light)
            .hotReload()
    }

    @ViewBuilder private var failure: some View {
        if let message = eventStore.failure {
            Text(message)
                .font(.allo(14, weight: 600))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.cardInk, in: .rect(cornerRadius: 20))
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
                .transition(.opacity)
                .onTapGesture { eventStore.failure = nil }
        }
    }
}

struct CalendarsView: View {
    @State private var address = ""

    var body: some View {
        let listed = eventStore.loaded.calendars, arriving = calendarStore.arriving
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                section("My calendars", listed.filter { $0.primary == true } + listed.filter { $0.owned && $0.primary != true }, arriving.filter(\.owned))
                section("Other calendars", listed.filter { !$0.owned && $0.primary != true }, arriving.filter { !$0.owned })
                NavigationLink { NewCalendar() } label: { Line(symbol: "plus") { RowText("New calendar", on: false) }.contentShape(.rect) }
                NavigationLink { AddCalendar(address: $address) } label: { Line(symbol: "calendar.badge.plus") { RowText("Add a calendar", on: false) }.contentShape(.rect) }
            }
            .buttonStyle(PressStyle())
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
            .animation(.snappy(duration: 0.25), value: listed.map(\.id) + arriving.map(\.id))
        }
        .calendarPage("Calendars")
        .hotReload()
    }

    @ViewBuilder private func section(_ title: String, _ listed: [CalendarListEntry], _ arriving: [CalendarListEntry]) -> some View {
        if !listed.isEmpty || !arriving.isEmpty {
            SectionTitle(title).padding(.horizontal, 6).padding(.top, 16).padding(.bottom, 4)
            ForEach(listed) { CalendarLine(calendar: $0) }
            ForEach(arriving) { CalendarName(calendar: $0, shown: true).opacity(0.4) }
        }
    }
}

struct SectionTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.allo(13, weight: 600))
            .foregroundStyle(Color.muted)
            .accessibilityAddTraits(.isHeader)
            .hotReload()
    }
}

private struct CalendarLine: View {
    let calendar: CalendarListEntry

    var body: some View {
        let shown = eventStore.isShown(calendar)
        HStack(spacing: 0) {
            Button { eventStore.toggle(calendar) } label: { CalendarName(calendar: calendar, shown: shown) }
                .buttonStyle(RowPress())
                .accessibilityAddTraits(shown ? .isSelected : [])
            NavigationLink { CalendarDetails(calendar) } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.soft)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Details of \(EventStore.label(calendar))")
        }
        .sensoryFeedback(.selection, trigger: shown)
        .hotReload()
    }
}

private struct CalendarName: View {
    let calendar: CalendarListEntry
    let shown: Bool

    var body: some View {
        HStack(spacing: 14) {
            ColorDot(tone: Tone(hex: calendar.backgroundColor), size: 22, checked: shown, hollow: !shown)
            Text(EventStore.label(calendar))
                .font(.row)
                .foregroundStyle(shown ? Color.cardInk : Color.muted)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .contentShape(.rect)
        .hotReload()
    }
}

struct ColorDot: View {
    let tone: Tone
    let size: CGFloat
    let checked: Bool
    var hollow = false

    var body: some View {
        Circle()
            .fill(tone.faint.opacity(hollow ? 0 : 1))
            .strokeBorder(tone.faint, lineWidth: 2)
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
            .font(.allo(13, weight: 400))
            .foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .hotReload()
    }
}

extension View {
    func calendarPage(_ title: String) -> some View {
        scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .background(.white)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).font(.allo(17, weight: 600)).foregroundStyle(Color.cardInk)
                }
            }
    }
}
