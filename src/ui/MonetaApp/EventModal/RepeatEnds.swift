import Moneta
import SwiftUI

struct RepeatEnds: View {
    private static let usualCount = 10
    private static let mostCount = 999

    @Binding var ends: RepeatEnd
    @Binding var open: Bool
    let start: Date
    let zone: TimeZone
    let accent: Color
    let keepTyping: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                keepTyping()
                withAnimation(.change) { open.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text("Ends").font(.row).foregroundStyle(Color.cardInk)
                    Spacer(minLength: 8)
                    Text(value).font(.text(14, weight: 600, digits: true)).foregroundStyle(open ? accent : Color.muted).lineLimit(1)
                    Chevron(open: open, accent: accent)
                }
                .padding(.horizontal, 6)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(RowPress())
            .accessibilityLabel("Repeat ends")
            .accessibilityValue(value)
            if open { choices.transition(.opacity) }
        }
        .clipped()
        .sensoryFeedback(.selection, trigger: ends)
        .hotReload()
    }

    private var value: String {
        switch ends {
        case .never: "Never"
        case .on: "On \(ends.name)"
        case .after: "After \(ends.name)"
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 0) {
            Choice(title: "Never", on: ends == .never, accent: accent) { pick(.never) }
            Choice(title: "On a date", on: lastDay != nil, accent: accent) {
                if lastDay == nil { pick(.day(of: calendar.date(byAdding: .month, value: 3, to: start)!, in: zone)) }
            }
            if let lastDay { wheel(lastDay).transition(.opacity) }
            Choice(title: "After a number of times", on: count != nil, accent: accent) {
                if count == nil { pick(.after(Self.usualCount)) }
            }
            if let count { counter(count).transition(.opacity) }
        }
        .padding(.leading, 12)
    }

    private var calendar: Calendar { .current(in: zone) }

    private var lastDay: Date? { ends.lastDay(in: zone) }

    private var count: Int? {
        if case .after(let count) = ends { count } else { nil }
    }

    private func pick(_ end: RepeatEnd) {
        keepTyping()
        withAnimation(.change) { ends = end }
    }

    private func wheel(_ lastDay: Date) -> some View {
        DatePicker("Last day", selection: Binding { lastDay } set: { ends = .day(of: $0, in: zone) },
                   in: min(lastDay, calendar.startOfDay(for: start))..., displayedComponents: .date)
            .datePickerStyle(.wheel)
            .labelsHidden()
            .environment(\.timeZone, zone)
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .clipped()
    }

    private func counter(_ count: Int) -> some View {
        let binding = Binding { count } set: { ends = .after(min(max($0, 1), Self.mostCount)) }
        return HStack(spacing: 10) {
            CountField(name: "Number of times", count: binding)
            Text(count == 1 ? "time" : "times").font(.row).foregroundStyle(Color.cardInk)
            Spacer(minLength: 0)
            Stepper("Number of times", value: binding, in: 1...Self.mostCount).labelsHidden()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
    }
}

private struct CountField: View {
    let name: String
    @Binding var count: Int
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        TextField("", text: $text)
            .focused($typing)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.center)
            .font(.text(15, weight: 600, digits: true))
            .frame(minWidth: 24, maxWidth: 44, minHeight: 34, maxHeight: 34)
            .background(Color.chipFill, in: .capsule)
            .accessibilityLabel(name)
            .onChange(of: text) { if let typed = Int(text) { count = typed } }
            .onChange(of: count, initial: true) { if Int(text) != count { text = String(count) } }
            .onChange(of: typing) { if !typing { text = String(count) } }
            .hotReload()
    }
}
