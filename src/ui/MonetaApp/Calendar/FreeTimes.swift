import Moneta
import SwiftUI

struct FreeTimes: View {
    private static let lengths = [30, 60, 120]

    @State private var shortest = 30
    @State private var days: [GuestAvailability.Day] = []
    @State private var skipped: Set<DateInterval> = []
    @State private var copies = 0
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                if days.isEmpty {
                    Text("No free time in your working hours.")
                        .font(.text(17, weight: 600))
                        .foregroundStyle(Color.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    list
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        }
        .background(Color.canvas)
        .onChange(of: shortest, initial: true) { find() }
        .sensoryFeedback(.selection, trigger: skipped)
        .sensoryFeedback(.success, trigger: copies)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .hotReload()
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Free times").font(.text(13, weight: 600)).foregroundStyle(Color.muted)
                Text(range).font(.text(21, weight: 600)).foregroundStyle(Color.cardInk).lineLimit(2).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            PopupMenu(groups: { [Self.lengths.map { minutes in PopupChoice(title: Self.name(of: minutes), on: minutes == shortest) { shortest = minutes } }] }) {
                Text(Self.name(of: shortest)).pill(.chipInk).frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel("Shortest free time")
            .accessibilityValue(Self.name(of: shortest))
        }
        .padding(.leading, 24)
        .padding(.trailing, 16)
        .padding(.top, 24)
        .padding(.bottom, 8)
    }

    private var list: some View {
        LazyVStack(alignment: .leading, spacing: 20) {
            ForEach(days, id: \.start) { day in
                VStack(alignment: .leading, spacing: 0) {
                    SectionTitle(EventForm.relativeDay(day.start)).padding(.horizontal, 6)
                    ForEach(day.times, id: \.self) { time in
                        Choice(title: Self.name(of: time), on: !skipped.contains(time), accent: .violetInk) { skipped.formSymmetricDifference([time]) }
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private var bar: some View {
        let text = self.text
        return HStack(spacing: 12) {
            Button { copy(text ?? "") } label: {
                Text("Copy").pill(text == nil ? .muted : .chipInk).frame(minHeight: 50).contentShape(.rect)
            }
            Button { ShareSheet.show(text ?? "") } label: {
                Text("Share")
                    .font(.text(16, weight: 600))
                    .foregroundStyle(text == nil ? Color.muted : .white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(text == nil ? .clear : Color.violet, in: .capsule)
                    .overlay { Capsule().strokeBorder(Color.rowOff, lineWidth: text == nil ? 1.5 : 0) }
                    .contentShape(.capsule)
            }
        }
        .buttonStyle(PressStyle())
        .disabled(text == nil)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(Color.canvas)
        .overlay(alignment: .top) {
            if copied {
                Toast(text: "Copied", shown: .seconds(2), trigger: copies) { copied = false }.offset(y: -44)
            }
        }
    }

    private var range: String {
        let first = days.first?.start ?? .now
        let last = days.last?.start ?? Self.end(after: first)
        return (first..<last).formatted(Date.IntervalFormatStyle.interval.month(.abbreviated).day())
    }

    private var text: String? {
        let lines = days.compactMap { day -> String? in
            let times = day.times.filter { !skipped.contains($0) }
            guard !times.isEmpty else { return nil }
            let date = day.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            return "\(date): \(times.map(Self.name(of:)).joined(separator: ", "))"
        }
        guard !lines.isEmpty else { return nil }
        let zone = TimeZone.current.localizedName(for: .generic, locale: .autoupdatingCurrent) ?? TimeZone.current.identifier
        return (lines + ["Times are in \(zone)"]).joined(separator: "\n")
    }

    private func find() {
        let range = DateInterval(start: .now, end: Self.end(after: .now))
        let owned = Set(eventStore.loaded.calendars.filter(\.owned).map(\.id)).union(phoneCalendars.listed.mine)
        let events = eventStore.loaded.events.filter { $0.calendar.map(owned.contains) == true }
        let busy = Occurrences(events, zone: .current).busy(in: range, except: "", skipping: [])
        days = Array(preferences.saved.workingHours.free(in: range, busy: busy, atLeast: shortest, zone: .current).prefix(5))
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        copies += 1
        withAnimation(.settle) { copied = true }
    }

    private static func end(after start: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: 14, to: start)!
    }

    private static func name(of minutes: Int) -> String {
        switch minutes {
        case 60: "1 hour"
        case 120: "2 hours"
        default: "\(minutes) min"
        }
    }

    private static func name(of time: DateInterval) -> String {
        let start = time.start.clock(in: .current, short: true), end = time.end.clock(in: .current, short: true)
        let sameHalf = end.hasSuffix("m") && start.hasSuffix(end.suffix(3))
        return "\(sameHalf ? String(start.dropLast(3)) : start) to \(end)"
    }
}
