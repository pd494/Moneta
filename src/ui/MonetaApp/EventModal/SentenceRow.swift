import Moneta
import SwiftUI

@MainActor @Observable final class TypedSentence {
    struct Ask: Equatable {
        let title: String
        let times: EventSentence.Times
        let known: Int
    }

    private static let pause = Duration.milliseconds(150)

    private(set) var offer: EventSentence?
    private(set) var known = 0
    @ObservationIgnored private var reader: EventSentenceReader?
    @ObservationIgnored private var dismissed: EventSentence?

    func meetPeople() async {
        let contacts = contactBook.people.map {
            Contact(person: $0.email, name: $0.name == $0.email ? nil : $0.name, email: $0.email, photo: nil)
        }
        let built = await Self.reader(eventStore.loaded, contacts)
        guard !Task.isCancelled else { return }
        reader = built
        known += 1
    }

    func read(_ ask: Ask) async {
        guard let reader, (try? await Task.sleep(for: Self.pause)) != nil else { return }
        let found = await Self.read(ask, with: reader)
        guard !Task.isCancelled else { return }
        show(found.flatMap { sentence in dismissed.map(sentence.offersSame) == true ? nil : sentence })
    }

    func dismiss() {
        dismissed = offer
        show(nil)
    }

    func use(in form: inout EventForm, _ times: inout EventStore.Sketch) -> Bool {
        guard let offer, offer.hasDetails, offer.text == form.title else { return false }
        form.title = offer.title
        if let place = offer.place { form.location = place }
        if let new = offer.times { (times.start, times.end, times.allDay) = (new.start, new.end, new.allDay) }
        if let rule = offer.rule { form.repeats = EventForm.repeating([rule], start: times.start) }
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
        await reader.read(ask.title, card: ask.times, in: .current)
    }
}

struct SentenceRow: View {
    let typed: TypedSentence
    @Binding var form: EventForm
    @Binding var times: EventStore.Sketch
    let tone: Tone

    var body: some View {
        let people = people
        VStack(alignment: .leading, spacing: 0) {
            if let offer = typed.offer, offer.hasDetails || !people.isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        if offer.hasDetails { details(offer) }
                        if !people.isEmpty { guests(people) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: typed.dismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.hint)
                            .frame(width: 40, height: 36)
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Dismiss suggestion")
                }
                .padding(.leading, 36)
                .padding(.top, 8)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { contactBook.load(asking: false) }
        .task(id: contactBook.people.count) { await typed.meetPeople() }
        .task(id: ask) { await typed.read(ask) }
        .hotReload()
    }

    private var ask: TypedSentence.Ask {
        TypedSentence.Ask(title: form.title, times: EventSentence.Times(start: times.start, end: times.end, allDay: times.allDay), known: typed.known)
    }

    private var people: [EventForm.Guest] {
        (typed.offer?.people ?? [])
            .map { EventForm.Guest(email: $0.email, name: $0.name ?? $0.email) }
            .filter { person in !form.guests.contains { $0.email == person.email } }
    }

    private func details(_ offer: EventSentence) -> some View {
        Button { withAnimation(.snappy(duration: 0.22)) { _ = typed.use(in: &form, &times) } } label: {
            Text("\(summary(offer)) \u{00B7} \(Text("tap to use").foregroundStyle(tone.ink.opacity(0.6)))")
                .font(.allo(14, weight: 600))
                .foregroundStyle(tone.ink)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minHeight: 36)
                .background(tone.fill, in: .rect(cornerRadius: 18, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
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

    private func summary(_ offer: EventSentence) -> String {
        let start = offer.times?.start ?? times.start
        let repeats = offer.rule.map { form.repeatText(EventForm.repeating([$0], start: start), start: start) }
        return [offer.times.map(when), repeats, offer.place].compactMap(\.self).joined(separator: " \u{00B7} ")
    }

    private func when(_ times: EventSentence.Times) -> String {
        let last = times.allDay ? times.end - 1 : times.end
        let oneDay = Calendar.current.isDate(times.start, inSameDayAs: last)
        if times.allDay { return oneDay ? EventForm.day(times.start) + " \u{00B7} All day" : EventForm.day(times.start) + " \u{2013} " + EventForm.day(last) }
        let end = (oneDay ? "" : EventForm.day(last) + ", ") + EventForm.clock(last)
        return EventForm.day(times.start) + " \u{00B7} " + EventForm.clock(times.start) + " \u{2013} " + end
    }
}
