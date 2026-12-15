import Moneta
import SwiftUI

struct EventDetail: View {
    let event: Event
    let calendar: CalendarListEntry?

    private var drawn: CalendarEvent { CalendarEvent(event, in: .current) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(drawn.label)
                        .font(.allo(24, weight: 700))
                        .foregroundStyle(Color.cardInk)
                        .strikethrough(drawn.declined)
                    Text(when)
                        .font(.allo(15, weight: 550))
                        .foregroundStyle(Color.muted)
                }
                if let calendar {
                    row("circle.fill", tint: drawn.tone.faint) { Text(calendar.name) }
                }
                if let location = event.location, !location.isEmpty {
                    row("mappin.and.ellipse") { Text(location) }
                }
                if let link = event.videoLink.flatMap(URL.init(string:)) {
                    row("video") {
                        Link("Join video call", destination: link)
                            .foregroundStyle(Color.violet)
                    }
                }
                if let organizer = event.organizer, event.attendees?.isEmpty != false {
                    row("person") { Text("Organized by \(organizer.displayName ?? organizer.email)") }
                }
                if let attendees = event.attendees, !attendees.isEmpty {
                    row("person.2") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(attendees, id: \.email) { attendee in
                                HStack(spacing: 8) {
                                    Image(systemName: Self.symbol(attendee.responseStatus))
                                        .foregroundStyle(Self.color(attendee.responseStatus))
                                    Text(attendee.displayName ?? attendee.email)
                                        .lineLimit(1)
                                    if attendee.organizer == true { tag("Organizer") }
                                    if attendee.optional == true { tag("Optional") }
                                }
                            }
                        }
                    }
                }
                if !reminders.isEmpty {
                    row("bell") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(reminders, id: \.self) { Text($0) }
                        }
                    }
                }
                if let description = event.description.map(Self.plain), !description.isEmpty {
                    row("text.alignleft") {
                        Text(description)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 20)
        }
        .background(.white)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .environment(\.colorScheme, .light)
        .hotReload()
    }

    private var when: String {
        guard drawn.allDay else {
            guard Calendar.current.isDate(drawn.start, inSameDayAs: drawn.end) else {
                return (drawn.start..<drawn.end).formatted(.interval.weekday().month().day().year().hour().minute())
            }
            return drawn.start.formatted(date: .complete, time: .omitted) + "\n" + (drawn.start..<drawn.end).formatted(.interval.hour().minute())
        }
        let last = Calendar.current.date(byAdding: .day, value: -1, to: drawn.end) ?? drawn.start
        if Calendar.current.isDate(last, inSameDayAs: drawn.start) || last < drawn.start { return drawn.start.formatted(date: .complete, time: .omitted) }
        return (drawn.start..<last).formatted(.interval.weekday().month().day().year())
    }

    private var reminders: [String] {
        let chosen = event.reminders?.useDefault == false ? event.reminders?.overrides ?? [] : calendar?.defaultReminders ?? []
        return chosen.sorted { $0.minutes < $1.minutes }.map { reminder in
            let before = Duration.seconds(reminder.minutes * 60).formatted(.units(allowed: [.weeks, .days, .hours, .minutes], width: .wide))
            return (reminder.minutes == 0 ? "At start" : "\(before) before") + (reminder.method == .email ? " by email" : "")
        }
    }

    private func row(_ symbol: String, tint: Color = .muted, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22)
            content()
                .font(.allo(15, weight: 500))
                .foregroundStyle(Color.cardInk)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.allo(11, weight: 600))
            .foregroundStyle(Color.muted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.cardInk.opacity(0.06), in: .capsule)
    }

    private static func symbol(_ response: Event.Response?) -> String {
        switch response {
        case .accepted: "checkmark.circle.fill"
        case .declined: "xmark.circle.fill"
        case .tentative: "questionmark.circle.fill"
        default: "circle"
        }
    }

    private static func color(_ response: Event.Response?) -> Color {
        switch response {
        case .accepted: Color(0x34C759)
        case .declined: .nowLine
        case .tentative: Tone.yellow.faint
        default: .muted
        }
    }

    private static func plain(_ html: String) -> String {
        html.replacing(/<br\s*\/?>|<\/p>|<\/li>/.ignoresCase(), with: "\n")
            .replacing(/<[^>]+>/, with: "")
            .replacing("&nbsp;", with: " ").replacing("&lt;", with: "<").replacing("&gt;", with: ">")
            .replacing("&quot;", with: "\"").replacing("&#39;", with: "'").replacing("&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
