import Moneta
import SwiftUI

struct SettingsList: View {
    let signingOut: Bool
    let show: (SettingChoices.Page) -> Void
    let leave: () -> Void
    @AppStorage(Appearance.key) private var appearance = Appearance.system

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let account = accountStore.profile { ProfileHeader(account: account).padding(.bottom, 10) }
            app
            Hairline(inset: 14 + SettingFact<EmptyView>.icon).padding(.vertical, 8)
            people
            foot
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 18)
        .cardSurface(UnevenRoundedRectangle.card(atBottom: true))
        .padding(.horizontal, -8)
        .hotReload()
    }

    @ViewBuilder private var app: some View {
        let saved = preferences.saved
        if !accountStore.needsCalendar {
            SettingFact(symbol: "calendar", title: "Calendars", open: { show(.calendars) }) { ShownColors() }
        }
        SettingFact(symbol: "plus.rectangle", title: "Events", open: { show(.section(.events)) }) { UsualEvent() }
        SettingFact(symbol: "bell", title: "Alerts", open: { show(.section(.alerts)) }) { FactText(saved.alerts && !eventAlerts.denied ? "On" : "Off") }
        SettingFact(symbol: "capsule", title: "Dynamic Island", open: { show(.section(.live)) }) {
            FactText(saved.live.kind != .none && liveEvents.allowed ? "On" : "Off")
        }
        SettingFact(symbol: "clock", title: "Time and week", open: { show(.section(.time)) }) {
            FactText(eventStore.weekStart.name)
        }
        SettingFact(symbol: "circle.lefthalf.filled", title: "Appearance", open: { show(.section(.appearance)) }) { FactText(appearance.name) }
    }

    @ViewBuilder private var people: some View {
        let connected = accountStore.accounts.filter { AccountKind.connections.contains($0.kind) }
        let names = connected.map(\.kind.name) + (healthStore.shown.isEmpty ? [] : ["Health"])
        SettingFact(symbol: "person.2", title: "Accounts", open: { show(.accounts) }) {
            if expired(accountStore.calendarAccounts) { signIn } else { AccountFaces() }
        }
        SettingFact(symbol: "link", title: "Connections", open: { show(.connections) }) {
            if expired(connected) { signIn } else { FactText(names.isEmpty ? "None" : names.joined(separator: ", ")) }
        }
    }

    private var signIn: some View { Text("Sign in").font(.rowValue).foregroundStyle(Color.nowLine) }

    private func expired(_ accounts: [Account]) -> Bool { accounts.contains { $0.status == .needsReauth } }

    private var foot: some View {
        HStack {
            Button(action: leave) { Text(signingOut ? "Signing out…" : "Sign out").pill(.chipInk, fill: .chipFill) }
                .buttonStyle(PressStyle())
                .disabled(signingOut)
            Spacer()
            version
        }
        .padding(.top, 10)
    }

    private var version: some View {
        let app = Bundle.main.infoDictionary ?? [:]
        return Text("Moneta \(app["CFBundleShortVersionString"] as? String ?? "") (\(app["CFBundleVersion"] as? String ?? ""))")
            .font(.text(12, weight: 400, digits: true))
            .foregroundStyle(Color.muted)
    }
}

struct SettingFact<Value: View>: View {
    static var icon: CGFloat { 22 * textSize.scale }

    let symbol: String
    let title: String
    let open: () -> Void
    @ViewBuilder let value: Value

    var body: some View {
        let layout = textSize.scale > 1.45 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        Button(action: open) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.symbol(16, weight: .bold)).foregroundStyle(Color.soft).frame(width: Self.icon).accessibilityHidden(true)
                layout {
                    Text(title).font(.rowValue).foregroundStyle(Color.cardInk).lineLimit(1).layoutPriority(1).frame(maxWidth: .infinity, alignment: .leading)
                    value
                }
            }
            .padding(8)
            .frame(minHeight: 50)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .padding(.horizontal, -8)
        .hotReload()
    }
}

private struct FactText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View { Text(text).font(.row).foregroundStyle(Color.muted).lineLimit(1).hotReload() }
}

private struct ShownColors: View {
    private static let most = 4

    var body: some View {
        let shown = eventStore.loaded.calendars.filter(eventStore.isShown)
        let tones = shown.map { Tone(hex: $0.backgroundColor) }.reduce(into: [Tone]()) { if !$0.contains($1) { $0.append($1) } }
        HStack(spacing: 4) {
            ForEach(tones.prefix(Self.most), id: \.self) { tone in
                Circle().fill(tone.faint).frame(width: 10, height: 10)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(shown.count) shown")
        .hotReload()
    }
}

private struct UsualEvent: View {
    var body: some View {
        let tone = Tone(hex: eventStore.home?.backgroundColor)
        HStack(spacing: 6) {
            Capsule().fill(tone.faint).frame(width: Tone.barWidth, height: 14)
            Text(EventForm.length(.distantPast, .distantPast + preferences.eventLength)).font(.text(13, weight: 600)).foregroundStyle(tone.ink).lineLimit(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, 9)
        .frame(minHeight: 26)
        .background(Color(light: tone.fill, dark: tone.faint.opacity(0.28)), in: .rect(cornerRadius: 7, style: .continuous))
        .hotReload()
    }
}

private struct AccountFaces: View {
    private static let most = 3

    var body: some View {
        let accounts = accountStore.calendarAccounts
        HStack(spacing: 4) {
            ForEach(accounts.prefix(Self.most)) { AccountFace(account: $0, size: 22) }
        }
        .accessibilityElement()
        .accessibilityLabel("\(accounts.count) connected")
        .hotReload()
    }
}
