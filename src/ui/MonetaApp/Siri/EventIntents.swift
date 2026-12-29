import AppIntents
import Moneta
import UIKit

struct AddEvent: AppIntent {
    static let title: LocalizedStringResource = "Add an Event"
    static let description = IntentDescription("Adds an event from a sentence, such as \u{201C}lunch tomorrow at noon\u{201D}. It never invites anyone.")

    @Parameter(title: "Event", requestValueDialog: "What's the event, and when?") var text: String
    @Parameter(title: "When") var when: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to my calendar") { \.$when }
    }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let typed = [text, when].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
        guard !typed.isEmpty else { throw $text.needsValueError("What's the event, and when?") }
        try await SiriData.read()
        guard let calendar = eventStore.home else { throw SiriError.noCalendar }
        let hour = Calendar.current.dateInterval(of: .hour, for: .now)!.end
        let card = EventSentence.Times(start: hour, end: hour + preferences.eventLength, allDay: false)
        guard let sentence = await EventSentenceReader(eventStore.loaded, contacts: []).read(typed, card: card, in: .current), let times = sentence.times else {
            throw $when.needsValueError("When is it?")
        }
        guard !sentence.title.isEmpty else { throw $text.needsValueError("What should the event be called?") }
        var edit = EventEdit()
        edit.title = sentence.title
        edit.location = sentence.place
        edit.recurrence = sentence.rule.map { [$0] }
        edit.setTimes(start: times.start, end: times.end, allDay: times.allDay, from: nil, zone: eventStore.drawn.zone)
        guard let id = eventStore.add(edit, in: calendar) else { throw SiriError.unsaved }
        try await SiriData.sendEvents()
        guard eventStore.loaded.events.contains(where: { $0.id == id || $0.recurringEventId == id }) else { throw SiriError.unsaved }
        let time = times.allDay ? "" : " at " + EventForm.clock(times.start)
        return .result(dialog: "Added \u{201C}\(sentence.title)\u{201D} on \(EventForm.day(times.start))\(time).")
    }
}

enum SiriDay: String, AppEnum {
    case today, tomorrow

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Day"
    static let caseDisplayRepresentations: [SiriDay: DisplayRepresentation] = [.today: "today", .tomorrow: "tomorrow"]
}

struct ReadDay: AppIntent {
    static let title: LocalizedStringResource = "Hear What's On"
    static let description = IntentDescription("Reads out your events and to-dos for today or tomorrow.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Day", default: .today) var day: SiriDay

    static var parameterSummary: some ParameterSummary { Summary("What's on \(\.$day)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        try await SiriData.freshen()
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: .now)
        let first = day == .today ? midnight : calendar.date(byAdding: .day, value: 1, to: midnight)!
        let end = calendar.date(byAdding: .day, value: 1, to: first)!
        let events = SiriData.events(from: max(first, .now), to: end)
        let blocked = Set(events.compactMap(\.todoID))
        let todos = SiriData.openTodos.filter { todo in
            !blocked.contains(todo.id) && todo.dueDate(in: .current).map { first <= $0 && $0 < end } == true
        }
        let text = SpokenDay(day.rawValue, events: events.map { ($0.label, $0.inAllDayRow ? nil : EventForm.clock($0.start)) }, todos: todos.map(\.title)).text
        return .result(value: text, dialog: "\(text)")
    }
}

struct NextEvent: AppIntent {
    static let title: LocalizedStringResource = "What's Next"
    static let description = IntentDescription("Tells you your next event.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication
    private static let reach: TimeInterval = 7 * 86400

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        try await SiriData.freshen()
        let now = Date.now
        let next = SiriData.events(from: now, to: now + Self.reach).filter { !$0.inAllDayRow && $0.start > now }.min { $0.start < $1.start }
        let text = next.map(Self.text) ?? "You have nothing coming up in the next 7 days."
        return .result(value: text, dialog: "\(text)")
    }

    @MainActor private static func text(_ row: CalendarEvent) -> String {
        let calendar = Calendar.current
        let day = calendar.isDateInToday(row.start) ? "" : calendar.isDateInTomorrow(row.start) ? "tomorrow " : EventForm.day(row.start) + " "
        let place = eventStore.event(row)?.placeName.map { ", at " + $0 } ?? ""
        return "\(row.label) is \(day)at \(EventForm.clock(row.start))\(place)."
    }
}

struct OpenDay: AppIntent {
    static let title: LocalizedStringResource = "Open a Day"
    static let description = IntentDescription("Opens a day in your calendar.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Day", kind: .date, requestValueDialog: "Which day?") var day: Date

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$day)") }

    @MainActor func perform() async throws -> some IntentResult {
        await UIApplication.shared.open(WidgetLink.day(day).url())
        return .result()
    }
}

struct JoinCall: AppIntent {
    static let title: LocalizedStringResource = "Join My Next Call"
    static let description = IntentDescription("Joins the call that is on now, or the next one today.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @MainActor func perform() async throws -> some IntentResult {
        try await SiriData.freshen()
        let now = Date.now
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        let calls = SiriData.events(from: now, to: end).filter { !$0.inAllDayRow }.sorted { $0.start < $1.start }.compactMap { eventStore.event($0)?.callLink }
        guard let call = calls.first else { throw SiriError.noCall }
        await UIApplication.shared.open(call)
        return .result()
    }
}
