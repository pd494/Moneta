import Moneta
import SwiftUI

struct SettingTiles: View {
    private static let gap: CGFloat = 12
    private static let largestText: CGFloat = 1.15

    let entries: [SettingEntry]
    let theme: Appearance
    let show: (SettingChoices.Page) -> Void

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: textSize.scale > Self.largestText ? 1 : 2)
        LazyVGrid(columns: columns, spacing: Self.gap) {
            ForEach(entries) { entry in
                Button { show(entry.page) } label: { SettingTile(entry: entry, theme: theme) }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(entry.page.title)
                    .accessibilityValue(entry.value ?? "")
            }
        }
        .hotReload()
    }
}

private struct SettingTile: View {
    private static let window: CGFloat = 92

    let entry: SettingEntry
    let theme: Appearance

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack { picture }
                .frame(maxWidth: .infinity)
                .frame(height: Self.window)
                .background(entry.icon.color.opacity(0.14))
                .clipShape(.rect(cornerRadius: 17, style: .continuous))
                .padding(6)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.page.title).font(.text(16, weight: 700)).foregroundStyle(Color.cardInk)
                Text(entry.value ?? "None yet").font(.text(14, weight: 500)).foregroundStyle(entry.urgent ? Color.nowLine : Color.muted).contentTransition(.numericText())
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingCard()
        .contentShape(.rect)
        .hotReload()
    }

    @ViewBuilder private var picture: some View {
        switch entry.icon {
        case .calendars: CalendarNames()
        case .appearance: ThemeSketch(theme: theme)
        case .events: NewEventSketch()
        case .alerts: AlertSketch(on: entry.value == "On")
        case .island: IslandSketch(on: entry.value == "On")
        case .time: Clocks()
        case .accounts: Faces()
        case .connections: Marks()
        case .health, .leave: SettingIconView(icon: entry.icon)
        }
    }
}

private struct CalendarNames: View {
    var body: some View {
        let shown = eventStore.loaded.calendars.filter(eventStore.isShown).prefix(3)
        VStack(alignment: .leading, spacing: 5) {
            ForEach(shown) { calendar in
                let tone = Tone(hex: calendar.backgroundColor)
                Text(EventStore.label(calendar))
                    .font(.allo(12, weight: 600))
                    .foregroundStyle(tone.onFaint)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: 21)
                    .background(tone.faint, in: .rect(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hotReload()
    }
}

private struct NewEventSketch: View {
    private static let hour: CGFloat = 40

    var body: some View {
        let minutes = CGFloat(preferences.saved.eventMinutes), tone = eventStore.homeTone
        ZStack(alignment: .topLeading) {
            VStack(spacing: Self.hour - 1) { ForEach(0..<3, id: \.self) { _ in Rectangle().fill(SettingIcon.events.color.opacity(0.2)).frame(height: 1) } }
            Text("New event")
                .font(.allo(12, weight: 600))
                .foregroundStyle(tone.onFaint)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: max(20, minutes / 60 * Self.hour - 3), alignment: .top)
                .background(tone.faint, in: .rect(cornerRadius: 7, style: .continuous))
                .padding(.leading, 22)
                .padding(.trailing, 12)
                .offset(y: 2)
        }
        .padding(.top, 14)
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.settle, value: minutes)
        .hotReload()
    }
}

private struct AlertSketch: View {
    let on: Bool

    var body: some View {
        let next = eventStore.events(on: .now).inDayOrder.first { !$0.inAllDayRow && !$0.declined && $0.start > .now }
        HStack(spacing: 8) {
            Capsule().fill(next?.tone.faint ?? SettingIcon.alerts.color).frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(next?.title ?? "Nothing next").font(.allo(12, weight: 700)).foregroundStyle(Color.cardInk)
                Text(next?.start.formatted(date: .omitted, time: .shortened) ?? "Enjoy the quiet").font(.allo(11, weight: 500, digits: true)).foregroundStyle(Color.muted)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: on ? "bell.fill" : "bell.slash.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(SettingIcon.alerts.color)
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .settingCard(corner: 14)
        .opacity(on ? 1 : 0.5)
        .padding(.horizontal, 10)
        .hotReload()
    }
}

private struct IslandSketch: View {
    let on: Bool

    var body: some View {
        HStack {
            Circle().fill(eventStore.homeTone.faint).frame(width: 12, height: 12)
            Spacer()
            Text("12m").font(.allo(13, weight: 700, digits: true)).foregroundStyle(.white)
        }
        .padding(.horizontal, 11)
        .opacity(on ? 1 : 0)
        .frame(width: on ? 122 : 84, height: 32)
        .background(.black, in: .capsule)
        .hotReload()
    }
}

private struct Clocks: View {
    var body: some View {
        TimelineView(.everyMinute) { moment in
            HStack(spacing: 10) {
                ClockFace(date: moment.date, zone: .current, size: 62)
                if let second = preferences.secondZone { ClockFace(date: moment.date, zone: second, size: 44) }
            }
        }
        .hotReload()
    }
}

private struct ClockFace: View {
    let date: Date
    let zone: TimeZone
    let size: CGFloat

    var body: some View {
        let seconds = date.timeIntervalSinceReferenceDate + Double(zone.secondsFromGMT(for: date))
        let hours = seconds / 3600
        ZStack {
            Circle().fill(Color.raised).shadow(color: .black.opacity(0.1), radius: 5, y: 2)
            hand(length: 0.24, width: 0.065, turn: hours / 12).foregroundStyle(Color.cardInk)
            hand(length: 0.34, width: 0.05, turn: hours).foregroundStyle(SettingIcon.time.color)
            Circle().fill(Color.cardInk).frame(width: size * 0.09, height: size * 0.09)
        }
        .frame(width: size, height: size)
        .hotReload()
    }

    private func hand(length: CGFloat, width: CGFloat, turn: Double) -> some View {
        Capsule()
            .frame(width: size * width, height: size * length)
            .offset(y: -size * length / 2)
            .rotationEffect(.degrees(turn.truncatingRemainder(dividingBy: 1) * 360))
    }
}

private struct Faces: View {
    var body: some View {
        let accounts = accountStore.calendarAccounts.prefix(3)
        Group {
            if accounts.isEmpty {
                SettingIconView(icon: .accounts)
            } else {
                HStack(spacing: -12) {
                    ForEach(accounts) { AccountFace(account: $0, size: 46).padding(3).background(Color.raised, in: .circle) }
                }
            }
        }
        .hotReload()
    }
}

private struct Marks: View {
    var body: some View {
        HStack(spacing: 10) {
            ForEach(IssueStore.providers, id: \.self) { kind in
                let linked = accountStore.account(kind) != nil
                SourceMark(source: kind.source, size: 26)
                    .frame(width: 48, height: 48)
                    .settingCard(corner: 15)
                    .opacity(linked ? 1 : 0.45)
            }
        }
        .hotReload()
    }
}
