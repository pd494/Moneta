import Moneta
import SwiftUI

@MainActor @Observable final class TypedSentence {
    struct Ask: Equatable {
        let title: String
        let plain: [String]
        let times: EventSentence.Times
        let known: Int
    }

    private struct Filled<Value: Equatable> {
        private(set) var before: Value?
        private var words: Value?

        mutating func fill(_ value: inout Value, with next: Value?) {
            guard next != words else { return }
            if let next {
                before = before ?? value
                (value, words) = (next, next)
            } else {
                if value == words, let before { value = before }
                self = Filled()
            }
        }
    }

    private static let pause = Duration.milliseconds(150)

    var plain: [String] = []
    private(set) var offer: EventSentence?
    private(set) var known = 0
    @ObservationIgnored private var reader: EventSentenceReader?
    @ObservationIgnored private var times = Filled<EventSentence.Times>()
    @ObservationIgnored private var place = Filled<String>()
    @ObservationIgnored private var repeats = Filled<EventForm.Repeat>()

    func meetPeople() async {
        let contacts = contactBook.people.map {
            Contact(person: $0.email, name: $0.name == $0.email ? nil : $0.name, email: $0.email, photo: nil)
        }
        let built = await Self.reader(eventStore.loaded, contacts)
        guard !Task.isCancelled else { return }
        reader = built
        known += 1
    }

    func ask(_ title: String, at now: EventStore.Sketch, in zone: TimeZone) -> Ask {
        Ask(title: title, plain: plain, times: times.before ?? EventSentence.Times(now, in: zone), known: known)
    }

    func read(_ ask: Ask, waiting: Bool = true) async {
        guard let reader else { return }
        if waiting, (try? await Task.sleep(for: Self.pause)) == nil { return }
        let found = await Self.read(ask, with: reader)
        if !Task.isCancelled { show(found) }
    }

    func title(of typed: String) -> String {
        guard let offer, offer.text == typed, !offer.title.isEmpty else { return typed }
        return offer.title
    }

    func fill(_ form: inout EventForm, _ sketch: inout EventStore.Sketch) {
        var now = EventSentence.Times(sketch, in: form.zone)
        let old = now
        times.fill(&now, with: offer?.times)
        if now != old {
            sketch.allDay = now.allDay
            sketch.start = now.allDay ? now.start : now.start.keepingWallTime(from: .current, to: form.zone)
            sketch.end = now.allDay ? now.end : sketch.start + now.end.timeIntervalSince(now.start)
        }
        sketch.title = title(of: form.title)
        place.fill(&form.location, with: offer?.place)
        repeats.fill(&form.repeats, with: offer?.rule.map { EventForm.repeating([$0], start: now.start) })
    }

    func use(in form: inout EventForm) -> Bool {
        guard let offer, offer.hasDetails, offer.text == form.title, !offer.title.isEmpty else { return false }
        form.title = offer.title
        (times, place, repeats, plain) = (Filled(), Filled(), Filled(), [])
        show(offer.used)
        return true
    }

    private func show(_ next: EventSentence?) {
        guard next != offer else { return }
        withAnimation(.snappy(duration: 0.22)) { offer = next }
    }

    @concurrent private static func reader(_ loaded: LoadedCalendars, _ contacts: [Contact]) async -> EventSentenceReader {
        EventSentenceReader(loaded, contacts: contacts)
    }

    @concurrent private static func read(_ ask: Ask, with reader: EventSentenceReader) async -> EventSentence? {
        await reader.read(ask.title, plain: ask.plain, card: ask.times, in: .current)
    }
}

struct SentenceRow: View {
    let typed: TypedSentence
    @Binding var form: EventForm
    @Binding var times: EventStore.Sketch

    var body: some View {
        let people = people, ask = typed.ask(form.title, at: times, in: form.zone)
        VStack(alignment: .leading, spacing: 0) {
            if !people.isEmpty {
                guests(people)
                    .padding(.leading, 36)
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { contactBook.load(asking: false) }
        .task(id: contactBook.people.count) { await typed.meetPeople() }
        .task(id: ask) { await typed.read(ask) }
        .onChange(of: typed.offer) { withAnimation(.snappy(duration: 0.22)) { typed.fill(&form, &times) } }
        .hotReload()
    }

    private var people: [EventForm.Guest] {
        (typed.offer?.people ?? [])
            .map { EventForm.Guest(email: $0.email, name: $0.name ?? $0.email) }
            .filter { person in !form.guests.contains { $0.email == person.email } }
    }

    private func guests(_ people: [EventForm.Guest]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(people, id: \.email) { person in
                    Button { withAnimation(.snappy(duration: 0.22)) { form.guests.append(person) } } label: {
                        Label("Add \(person.name)", systemImage: "person.badge.plus").pill(Color.chipInk, fill: Color.chipFill)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityHint(person.email)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}

extension EventSentence {
    @MainActor func understood(from start: Date) -> Understood {
        let first = times?.start ?? start
        let repeats = rule.map { EventForm.repeating([$0], start: first).text(start: first) }
        return Understood(text: text, phrases: phrases, spoken: [times?.text, repeats, place].compactMap(\.self).joined(separator: ", "))
    }
}

extension EventSentence.Times {
    fileprivate init(_ sketch: EventStore.Sketch, in zone: TimeZone) {
        let start = sketch.allDay ? sketch.start : sketch.start.keepingWallTime(from: zone, to: .current)
        self.init(start: start, end: start + sketch.end.timeIntervalSince(sketch.start), allDay: sketch.allDay)
    }

    @MainActor fileprivate var text: String {
        let last = allDay ? end - 1 : end
        let oneDay = Calendar.current.isDate(start, inSameDayAs: last)
        if allDay { return oneDay ? EventForm.day(start) + " \u{00B7} All day" : EventForm.day(start) + " \u{2013} " + EventForm.day(last) }
        let close = (oneDay ? "" : EventForm.day(last) + ", ") + EventForm.clock(last)
        return EventForm.day(start) + " \u{00B7} " + EventForm.clock(start) + " \u{2013} " + close
    }
}
